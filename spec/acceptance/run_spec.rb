# frozen_string_literal: true

require 'fileutils'
require 'json'
require 'open3'
require 'rexml/document'
require 'tmpdir'

# Builds a control repo with two commits and runs the real command on it.
RSpec.describe 'onceover run catalog_diff' do
  before(:all) do
    @repo = File.realpath(Dir.mktmpdir('control-repo-'))
    write('Puppetfile', "forge 'https://forgeapi.puppet.com'\n")
    write('environment.conf', <<~CONF)
      modulepath = site-modules:modules:$basemodulepath
      manifest = manifests/site.pp
    CONF
    write('manifests/site.pp', <<~PUPPET)
      node 'web01.example.com' { notify { 'old node block': } }
      node default { notify { 'default node block': } }
    PUPPET
    write('.gitattributes', "site-modules/role/manifests/web.pp export-ignore\n")
    write('spec/onceover.yaml', <<~YAML)
      classes:
        - role::web
        - role::same
        - role::only_new
        - role::only_old
        - role::cycle
        - role::no_source
      nodes:
        - web01
      node_groups: {}
      class_groups: {}
      test_matrix:
        - web01:
            classes: 'all_classes'
            tests: 'spec'
    YAML
    write('spec/factsets/web01.json', JSON.generate(
                                        name: 'web01',
                                        values: { kernel: 'Linux',
                                                  os: { name: 'RedHat', family: 'RedHat',
                                                        release: { major: '9', full: '9.6' }, }, },
                                        trusted: { certname: 'web01.example.com', pp_role: 'web' },
                                      ))
    write('site-modules/role/manifests/same.pp', "class role::same {\n  notify { 'same': }\n}\n")
    write('site-modules/role/manifests/web.pp', <<~PUPPET)
      class role::web {
        package { 'httpd': ensure => '1.0' }
        file { '/etc/motd': source => 'puppet:///modules/role/motd' }
        user { 'web': password => Sensitive('old-secret') }
        notify { "${trusted['certname']} is ${trusted['extensions']['pp_role']}": }
      }
    PUPPET
    write('site-modules/role/files/motd', "old text\n")
    write('site-modules/role/manifests/only_old.pp', "class role::only_old {\n  notify { 'x': }\n}\n")
    write('site-modules/role/manifests/cycle.pp', "class role::cycle {\n  notify { ['a', 'b']: }\n}\n")
    write('site-modules/role/manifests/no_source.pp', <<~PUPPET)
      class role::no_source {
        file { '/etc/app.conf': source => 'puppet:///modules/role/app.conf' }
      }
    PUPPET
    write('site-modules/role/files/app.conf', "setting\n")
    git('init', '-q', '-b', 'production')
    commit('old')

    git('switch', '-q', '-c', 'change')
    edit('site-modules/role/manifests/web.pp') { |text| text.sub('1.0', '2.0').sub('old-secret', 'new-secret') }
    write('site-modules/role/files/motd', "new text\n")
    write('site-modules/role/manifests/only_new.pp', "class role::only_new {\n  notify { 'x': }\n}\n")
    write('site-modules/role/manifests/only_old.pp', "class role::only_old {\n  fail('broken on purpose')\n}\n")
    edit('site-modules/role/manifests/cycle.pp') do |text|
      text.sub(/^}/, "  Notify['a'] -> Notify['b'] -> Notify['a'] }")
    end
    FileUtils.rm(File.join(@repo, 'site-modules/role/files/app.conf'))
    edit('manifests/site.pp') { |text| text.sub('old node', 'new node') }
    commit('new')
    git('switch', '-q', '-c', 'merged', 'production')
    git('merge', '-q', '--no-ff', '-m', 'merge', 'change')
    git('switch', '-q', 'production')
    # Work in progress must not end up in either side.
    write('site-modules/role/manifests/same.pp', 'not even Puppet code')
    @status_before = git('status', '--porcelain')
  end

  after(:all) { FileUtils.rm_rf(@repo) }

  def write(path, content)
    file = File.join(@repo, path)
    FileUtils.mkdir_p(File.dirname(file))
    File.write(file, content)
  end

  def edit(path)
    write(path, yield(File.read(File.join(@repo, path))))
  end

  def git(*)
    env = { 'GIT_CONFIG_GLOBAL' => File::NULL, 'GIT_CONFIG_SYSTEM' => File::NULL }
    output, status = Open3.capture2e(env, 'git', '-c', 'user.name=test', '-c', 'user.email=test@example.com', *,
                                     chdir: @repo)
    raise output unless status.success?

    output
  end

  def commit(message)
    git('add', '--all')
    git('commit', '-q', '-m', message)
  end

  def catalog_diff(*, env: {}, chdir: @repo)
    Open3.capture2e(env, 'onceover', 'run', 'catalog_diff', *, chdir: chdir)
  end

  def saved(path)
    File.join(@repo, '.onceover/catalog_diff', path)
  end

  def summary
    JSON.parse(File.read(saved('summary.json')))
  end

  def junit
    REXML::Document.new(File.read(saved('junit.xml'))).root
  end

  context 'with roles that compile from both versions' do
    before(:all) do
      @output, @status = catalog_diff('--from', 'production', '--to', 'change', '--classes', 'role::web,role::same')
    end

    it 'exits 0' do
      expect(@status.exitstatus).to eq(0), @output
    end

    it 'summarizes a complete run' do
      expect(summary).to eq(
        'complete' => true,
        'old' => { 'ref' => 'production', 'commit' => git('rev-parse', 'production').strip },
        'new' => { 'ref' => 'change', 'commit' => git('rev-parse', 'change').strip },
        'filters' => { 'classes' => 'role::web,role::same' }, 'diff_options' => {},
        'expected' => 2, 'compared' => 2, 'changed' => 2,
        'added' => [], 'failures' => [], 'errors' => []
      )
      expect(@output).to include('Compared 2 of 2 catalogs, 2 changed')
    end

    it 'reports the changed resources' do
      report = JSON.parse(File.read(saved('report.json')))
      changed = report['role::web on web01']['differences_as_diff'].keys
      expect(report).to include('total_nodes' => 2, 'with_changes' => 2)
      expect(changed).to contain_exactly('package[httpd]', 'file[/etc/motd]', 'user[web]')
    end

    it 'shows the edit to a file served from a module' do
      expect(@output).to include('-old text', '+new text')
    end

    it 'uses the node block of site.pp from each version' do
      report = JSON.parse(File.read(saved('report.json')))['role::same on web01']
      expect(report['only_in_old']).to eq(['notify[old node block]'])
      expect(report['only_in_new']).to eq(['notify[new node block]'])
    end

    it 'uses the trusted facts in the factset' do
      expect(File.read(saved('new/role::web on web01.json'))).to include('web01.example.com is web')
    end

    it 'writes a Markdown report with each change' do
      markdown = File.read(saved('summary.md'))
      expect(markdown).to include('**2 of 2 compared catalogs changed.**', '| role::web on web01 | 3 | 1 | 1 |')
      expect(markdown).to include("  Package[httpd]\n-   ensure: 1.0\n+   ensure: 2.0\n", "\n-old text\n+new text\n")
    end

    it 'writes a JUnit report in which every test passes' do
      expect(%w[tests failures errors].map { |name| junit.attributes[name] }).to eq(%w[2 0 0])
      changed = junit.elements["testcase[starts-with(@name, 'role::web on web01 (')]"]
      expect(changed.elements['system-out'].text).to include('Package[httpd]')
    end

    it 'writes no Sensitive value in plain text' do
      files = Dir.glob(saved('**/*')).select { |file| File.file?(file) }
      leaks = files.select { |file| File.read(file).match?(/(old|new)-secret/) }
      expect(files).not_to be_empty
      expect(leaks).to be_empty
      expect(@output).not_to match(/(old|new)-secret/)
    end

    it 'leaves the working copy and the index alone' do
      expect(git('status', '--porcelain').lines.grep_v(/\.onceover/).join).to eq(@status_before)
    end
  end

  context 'with options that take resources and parameters out of the comparison' do
    before(:all) do
      @output, @status = catalog_diff(
        '--from', 'production', '--to', 'change', '--classes', 'role::web,role::same',
        '--fail_on_changes', '--exclude_classes', '--exclude_defined_resources',
        '--exclude_resource_types', 'package, notify', '--ignore_parameters', 'password,content'
      )
    end

    it 'shows no change that is left, so --fail_on_changes has nothing to fail on' do
      expect(@status.exitstatus).to eq(0), @output
      expect(@output).to include('Compared 2 of 2 catalogs, 0 changed')
      expect(@output).not_to include('Package[httpd]', '+new text')
    end

    it 'says what it left out' do
      left_out = 'Left out of the comparison: classes; resources of types with :: in the name; ' \
                 'resources of type Package, Notify; the parameters password, content'
      expect([@output, File.read(saved('summary.md'))]).to all(include(left_out))
      expect(summary['diff_options']).to eq(
        'exclude_classes' => true, 'exclude_defined_resources' => true,
        'exclude_resource_types' => 'Package,Notify', 'ignore_parameters' => 'password,content'
      )
    end
  end

  context 'with roles that compile from one version only' do
    before(:all) { @output, @status = catalog_diff('--from', 'production', '--to', 'change') }

    it 'exits 1' do
      expect(@status.exitstatus).to eq(1), @output
    end

    it 'names the role, the version and the error' do
      expect(@output).to match(/role::only_old on web01 does not compile from change:\n.*broken on purpose/)
    end

    it 'does not treat a role that the new version adds as a failure' do
      expect(@output).to include("role::only_new on web01 is new: production doesn't have its class")
      expect(@output).not_to include('role::only_new on web01 does not compile')
      expect(@output).to include('Compared 4 of 6 catalogs, 4 changed, 1 new')
    end

    it 'names a role that compiles but has a dependency cycle' do
      expect(@output).to match(/role::cycle on web01 does not compile from change:\n.*dependency cycle/)
    end

    it 'names a file whose source the new version no longer has' do
      expect(@output).to include("role::no_source on web01 has a file source that is missing from change:\n  " \
                                 'File[/etc/app.conf]: puppet:///modules/role/app.conf')
    end

    it 'summarizes the failures' do
      expect(summary).to include('complete' => false, 'expected' => 6, 'compared' => 4, 'errors' => [],
                                 'added' => ['role::only_new on web01'])
      expect(summary['failures']).to contain_exactly(
        { 'catalog' => 'role::only_old on web01', 'side' => 'new', 'message' => /broken on purpose/ },
        { 'catalog' => 'role::cycle on web01', 'side' => 'new', 'message' => /dependency cycle/ },
        { 'catalog' => 'role::no_source on web01', 'side' => 'new', 'message' => /\AFile\[.*app\.conf\z/ },
      )
    end

    it 'lists the failures in the Markdown report, without temporary paths' do
      markdown = File.read(saved('summary.md'))
      expect(markdown).to include('**This comparison is incomplete:** 4 of 6 catalogs were compared')
      expect(markdown).to match(/\*\*role::only_old on web01\*\* does not compile from change:.*broken on purpose/m)
      expect(markdown).to include('(file: site-modules/role/manifests/only_old.pp, line: 2')
      expect(markdown).to include("### New catalogs\n\n`production` doesn't have these classes",
                                  "\n- role::only_new on web01\n")
    end

    it 'lists the failures in the JUnit report' do
      expect(%w[tests failures errors].map { |name| junit.attributes[name] }).to eq(%w[6 3 0])
      expect(junit.elements["testcase[@name='role::only_old on web01']/failure"].text).to include('broken on purpose')
      expect(junit.elements["testcase[@name='role::only_new on web01 (new)']/failure"]).to be_nil
    end

    it 'still compares the other roles' do
      expect(@output).to include('Package[httpd]')
    end
  end

  context 'with a role that the new version adds' do
    before(:all) do
      classes = 'role::only_new,role::same'
      @output, @status = catalog_diff('--from', 'production', '--to', 'change', '--classes', classes)
    end

    it 'exits 0' do
      expect(@status.exitstatus).to eq(0), @output
    end

    it 'summarizes a complete run' do
      expect(summary).to include('complete' => true, 'expected' => 2, 'compared' => 1, 'failures' => [],
                                 'added' => ['role::only_new on web01'])
    end
  end

  context 'with --fail_on_changes' do
    before(:all) do
      @output, @status = catalog_diff('--from', 'production', '--to', 'change',
                                      '--classes', 'role::only_new,role::same', '--fail_on_changes')
    end

    it 'exits 2 for a complete run with a changed and a new catalog' do
      expect(@status.exitstatus).to eq(2), @output
      expect(summary).to include('complete' => true, 'changed' => 1, 'added' => ['role::only_new on web01'])
    end

    it 'fails their tests in the JUnit report' do
      expect(%w[tests failures errors].map { |name| junit.attributes[name] }).to eq(%w[2 2 0])
      expect(junit.elements["testcase[@name='role::same on web01']/failure"].attributes['message']).to eq('2 changes')
      expect(junit.elements["testcase[@name='role::only_new on web01']/failure"].attributes['message']).to eq('new')
    end
  end

  context 'with a merge commit as the new version' do
    it 'names the commit that it merges' do
      catalog_diff('--from', 'production', '--to', 'merged', '--classes', 'role::same')
      commits = %w[production merged change].map { |ref| git('rev-parse', '--short=7', ref).strip }
      expect(File.read(saved('summary.md'))).to include(
        "From `production` (#{commits[0]}) to `merged` (#{commits[1]}, which merges #{commits[2]})", '<details open>'
      )
    end

    # git hides the parents of the last commit that a shallow checkout has.
    it 'names it in a shallow checkout, too' do
      Dir.mktmpdir do |dir|
        git('clone', '-q', '--depth', '1', '--branch', 'merged', "file://#{@repo}", dir)
        git('-C', dir, 'fetch', '-q', '--depth', '1', 'origin', 'production:production')
        output, status = catalog_diff('--from', 'production', '--classes', 'role::same', chdir: dir)
        expect(status.exitstatus).to eq(0), output
        merged = git('rev-parse', '--short=7', 'change').strip
        expect(File.read(File.join(dir, '.onceover/catalog_diff/summary.md'))).to include(", which merges #{merged})")
      end
    end
  end

  context 'when onceover stops before it has compiled everything' do
    it 'reports the rest as not compiled, also if it is missing from both versions' do
      catalog_diff('--from', 'change', '--to', 'change', env: { 'CI_SPEC_OPTIONS' => '--fail-fast --order defined' })
      missing = summary['failures'].select { |failure| failure['message'].start_with?('not compiled') }
      expect(summary).to include('complete' => false, 'expected' => 6)
      expect(missing.map { |failure| failure['side'] }.uniq).to eq(%w[old new])
    end
  end

  context 'when onceover fails for another reason' do
    it 'exits 1 and names the log' do
      write('.onceover/hook.rb', "RSpec.configure { |config| config.after(:suite) { raise 'suite hook' } }")
      env = { 'CI_SPEC_OPTIONS' => "--require #{@repo}/.onceover/hook.rb" }
      output, status = catalog_diff('--from', 'production', '--classes', 'role::web', env: env)
      expect(status.exitstatus).to eq(1), output
      expect(output).to match(/onceover failed for production, see .*old\.log/)
      expect(summary).to include('complete' => false, 'failures' => [], 'errors' => [/production/, /HEAD/])
    end
  end

  context 'when nothing can be compared' do
    it 'leaves no report from an earlier run' do
      write('.onceover/catalog_diff/report.json', '{}')
      _output, status = catalog_diff('--from', 'production', '--to', 'change', '--classes', 'role::only_old')
      expect([status.exitstatus, File.exist?(saved('report.json'))]).to eq([1, false])
    end

    it 'leaves no report when a ref does not exist' do
      write('.onceover/catalog_diff/report.json', '{}')
      catalog_diff('--from', 'nope')
      expect(File.exist?(saved('report.json'))).to be(false)
    end

    it 'says why in the summary' do
      catalog_diff('--from', 'nope')
      expect(junit.elements['testcase/error'].text).to include('nope is not a branch')
      expect(File.read(saved('summary.md'))).to include('nope is not a branch')
      expect(summary).to include('complete' => false, 'compared' => 0, 'changed' => nil)
      expect(summary['errors']).to match([/nope is not a branch, tag or commit/])
    end
  end

  context 'with bad options' do
    it 'needs --from' do
      output, status = catalog_diff
      expect([output, status.exitstatus]).to match([/--from is required/, 1])
    end

    it 'names a ref that does not exist' do
      output, status = catalog_diff('--from', 'nope')
      expect([output, status.exitstatus]).to match([/nope is not a branch, tag or commit/, 1])
    end

    it 'needs a name for an option that takes a list' do
      output, status = catalog_diff('--from', 'production', '--ignore_parameters', ' , ')
      expect([output, status.exitstatus]).to match([/--ignore_parameters needs at least one name/, 1])
    end

    it 'replaces the reports of an earlier run' do
      [[], %w[--from production --catalog_diff /nonexistent], ['--from', 'production', '--ignore_parameters', ' , ']]
        .each do |arguments|
        write('.onceover/catalog_diff/report.json', '{}')
        write('.onceover/catalog_diff/summary.json', '{"complete": true}')
        catalog_diff(*arguments)
        expect(File.exist?(saved('report.json'))).to be(false), arguments.join(' ')
        expect(summary).to include('complete' => false, 'errors' => [String]), arguments.join(' ')
      end
    end

    it 'refuses options it would ignore' do
      output, status = Open3.capture2e('onceover', '--puppetfile', 'x', 'run', 'catalog_diff', '--from', 'production',
                                       chdir: @repo)
      expect([output, status.exitstatus]).to match([/not supported by catalog_diff: --puppetfile/, 1])
    end
  end
end
