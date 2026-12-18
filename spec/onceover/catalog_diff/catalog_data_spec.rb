# frozen_string_literal: true

require 'puppet'
require 'tmpdir'
require 'onceover/catalog_diff/catalog_data'

RSpec.describe Onceover::CatalogDiff::CatalogData do
  before(:all) do
    unless Puppet.settings.global_defaults_initialized?
      Puppet.initialize_settings(['--confdir', Dir.tmpdir, '--vardir', Dir.tmpdir])
    end
  end

  around do |example|
    Dir.mktmpdir do |dir|
      @dir = dir
      example.run
    end
  end

  def write(path, content)
    file = File.join(@dir, path)
    FileUtils.mkdir_p(File.dirname(file))
    File.binwrite(file, content)
  end

  def data(type, values, sensitive: [], exported: false)
    catalog = Puppet::Resource::Catalog.new('node.example.com')
    resource = Puppet::Resource.new(type, '/x', parameters: values)
    resource.sensitive_parameters = sensitive
    resource.exported = exported
    catalog.add_resource(resource)
    module_path = %w[site modules].map { |name| File.join(@dir, name) }
    described_class.new(catalog, module_path)
  end

  def parameters(...)
    data(...).to_h['resources'].first['parameters']
  end

  def missing(values, **)
    data('File', values, **).missing
  end

  describe 'files served from a module' do
    it 'adds the content' do
      write('modules/web/files/motd', "hello\n")
      expect(parameters('File', { source: 'puppet:///modules/web/motd' })).to include('content' => "hello\n")
    end

    it 'uses the first source that exists' do
      write('modules/web/files/b', 'b')
      write('modules/web/files/c', 'c')
      source = %w[a b c].map { |name| "puppet:///modules/web/#{name}" }
      expect(parameters('File', { source: source })).to include('content' => 'b')
    end

    it 'only looks in the first module with that name' do
      write('site/web/files/other', '')
      write('modules/web/files/motd', 'hidden')
      expect(parameters('File', { source: 'puppet:///modules/web/motd' })).not_to have_key('content')
    end

    it 'uses a checksum for binary files' do
      write('modules/web/files/logo', "\x89PNG\0".b)
      content = parameters('File', { source: 'puppet:///modules/web/logo' })['content']
      expect(content).to match(/\ABinary file \[sha256 \h{64}\]\z/)
    end

    it 'lists the files of a directory' do
      write('modules/web/files/conf.d/b.conf', 'b')
      write('modules/web/files/conf.d/.a', 'a')
      content = parameters('File', { source: 'puppet:///modules/web/conf.d', recurse: true })['content']
      expect(content).to match(/\A\h{64}  \.a\n\h{64}  b\.conf\n\z/)
    end

    it 'ignores the files of a directory that is not copied recursively' do
      write('modules/web/files/conf.d/a', 'a')
      expect(parameters('File', { source: 'puppet:///modules/web/conf.d' })).not_to have_key('content')
    end

    it 'ignores a query string, as Puppet does' do
      write('modules/web/files/motd', "hello\n")
      expect(parameters('File', { source: 'puppet:///modules/web/motd?environment=production' }))
        .to include('content' => "hello\n")
    end

    it 'leaves other sources alone' do
      expect(parameters('File', { source: 'https://example.com/x' })).to eq('source' => 'https://example.com/x')
    end
  end

  describe 'files with a source that does not exist' do
    it 'lists the file and its source' do
      write('modules/web/files/motd', '')
      expect(missing({ source: 'puppet:///modules/web/nope' })).to eq(['File[/x]: puppet:///modules/web/nope'])
    end

    it 'lists a file from a module that does not exist' do
      expect(missing({ source: 'puppet:///modules/nope/motd' })).to eq(['File[/x]: puppet:///modules/nope/motd'])
    end

    it 'lists a file that is to be removed, because the agent fails on that as well' do
      expect(missing({ ensure: 'absent', source: 'puppet:///modules/web/nope' })).not_to be_empty
    end

    it 'lists all sources if none of them exists' do
      sources = %w[a b].map { |name| "puppet:///modules/web/#{name}" }
      expect(missing({ source: sources })).to eq(["File[/x]: #{sources.join(', ')}"])
    end

    it 'accepts a file with one source that exists' do
      write('modules/web/files/b', '')
      expect(missing({ source: %w[a b].map { |name| "puppet:///modules/web/#{name}" } })).to be_empty
    end

    it 'accepts a directory that is not copied recursively' do
      write('modules/web/files/conf.d/a', '')
      expect(missing({ source: 'puppet:///modules/web/conf.d' })).to be_empty
    end

    it 'lists a source with a query string by its path' do
      write('modules/web/files/motd', '')
      sources = %w[motd nope].map { |name| "puppet:///modules/web/#{name}?environment=production" }
      expect([missing({ source: sources[0] }), missing({ source: sources[1] })])
        .to eq([[], ["File[/x]: #{sources[1]}"]])
    end

    it 'shows a Sensitive source as the same hash as the catalog' do
      file = data('File', { source: 'puppet:///modules/web/secret-path' }, sensitive: [:source])
      expect(file.missing).to eq(["File[/x]: #{file.to_h['resources'].first['parameters']['source']}"])
      expect(file.missing.first).to match(%r{\AFile\[/x\]: Sensitive \[hash \h{64}\]\z})
    end

    it 'does not judge a file on a server with a name' do
      expect(missing({ source: 'puppet://files.example.com/modules/web/nope' })).to be_empty
    end

    it 'does not judge a file with a source outside the modules' do
      expect(missing({ source: ['puppet:///modules/web/nope', 'https://example.com/x'] })).to be_empty
    end

    it 'does not judge a file with content or without a source' do
      expect([missing({ content: 'x' }), missing({ ensure: 'file' })]).to eq([[], []])
    end

    it 'does not judge an exported file' do
      expect(missing({ source: 'puppet:///modules/web/nope' }, exported: true)).to be_empty
    end
  end

  describe 'Sensitive values' do
    it 'hashes sensitive parameters' do
      password = parameters('User', { password: 'hunter2' }, sensitive: [:password])['password']
      expect(password).to match(/\ASensitive \[hash \h{64}\]\z/)
    end

    it 'hashes values nested in other data' do
      value = { 'users' => [{ 'password' => Puppet::Pops::Types::PSensitiveType::Sensitive.new('hunter2') }] }
      result = parameters('Custom', { settings: value })
      expect(result.dig('settings', 'users', 0, 'password')).to match(/\ASensitive \[hash \h{64}\]\z/)
      expect(result.to_s).not_to include('hunter2')
    end

    it 'gives different values a different hash' do
      first, second = %w[one two].map do |value|
        parameters('User', { password: value }, sensitive: [:password])['password']
      end
      expect(first).not_to eq(second)
    end
  end
end
