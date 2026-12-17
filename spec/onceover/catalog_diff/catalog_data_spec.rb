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

  def parameters(type, values, sensitive: [])
    catalog = Puppet::Resource::Catalog.new('node.example.com')
    resource = Puppet::Resource.new(type, '/x', parameters: values)
    resource.sensitive_parameters = sensitive
    catalog.add_resource(resource)
    module_path = %w[site modules].map { |name| File.join(@dir, name) }
    described_class.new(catalog, module_path).to_h['resources'].first['parameters']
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

    it 'leaves other sources alone' do
      expect(parameters('File', { source: 'https://example.com/x' })).to eq('source' => 'https://example.com/x')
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
