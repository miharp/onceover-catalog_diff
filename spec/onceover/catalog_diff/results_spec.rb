# frozen_string_literal: true

require 'json'
require 'onceover/catalog_diff/results'
require 'rexml/document'
require 'tmpdir'

RSpec.describe Onceover::CatalogDiff::Results do
  around do |example|
    Dir.mktmpdir do |dir|
      @dir = dir
      example.run
    end
  end

  let(:results) { described_class.new(@dir, { 'old' => 'main', 'new' => 'HEAD' }, {}).tap(&:clear) }

  def report(catalogs)
    entries = catalogs.transform_values do |added|
      { 'only_in_old' => [], 'only_in_new' => added, 'params_in_old' => {}, 'params_in_new' => {},
        'content_differences' => {}, }
    end
    names = catalogs.keys.map { |name| "#{name}\n" }.join
    %w[old new].each { |side| File.write(results.path(side, 'expected'), names) }
    catalogs.each_key { |name| %w[old new].each { |side| File.write(results.path(side, "#{name}.json"), '{}') } }
    File.write(results.path('report.json'),
               JSON.generate(entries.merge('total_nodes' => catalogs.size, 'with_changes' => 1)))
  end

  def fail_with(message)
    report('a on b' => [])
    File.write(results.path('new', 'a on b.failed'), message)
    results.write_reports
  end

  def markdown
    File.read(results.path('summary.md'), encoding: 'UTF-8')
  end

  def junit
    REXML::Document.new(File.read(results.path('junit.xml'))).root
  end

  def test_names
    junit.get_elements('testcase').map { |test| test.attributes['name'] }
  end

  it 'lists only changed catalogs in Markdown, those with the most changes first' do
    report('a on n' => ['file[1]'], 'b on n' => %w[file[1] file[2]], 'c on n' => [])
    results.write_reports
    expect(markdown.scan(/^\| (\w) on n/).flatten).to eq(%w[b a])
    expect(junit.attributes['tests']).to eq('3')
  end

  it 'counts the changes in the name of a JUnit test' do
    report('a on n' => ['file[1]'], 'b on n' => %w[file[1] file[2]], 'c on n' => [])
    results.write_reports
    expect(test_names).to eq(['a on n (1 change)', 'b on n (2 changes)', 'c on n'])
  end

  it 'keeps the plain name of a JUnit test that fails' do
    report('a on n' => ['file[1]'])
    File.write(results.path('new', 'a on n.failed'), 'broken')
    results.write_reports
    expect(test_names).to eq(['a on n'])
  end

  def missing_class(name)
    "Evaluation Error: Could not find class ::#{name} for n (line: 1, column: 1) on node n"
  end

  it 'lists a catalog as added if only the old version lacks its class' do
    File.write(results.path('old', 'role::a on n.failed'), missing_class('role::a'))
    File.write(results.path('new', 'role::a on n.json'), '{}')
    expect([results.added, results.failures]).to eq([['role::a on n'], []])
  end

  it 'keeps the failure if the old version lacks another class' do
    File.write(results.path('old', 'role::a on n.failed'), missing_class('role::ab'))
    File.write(results.path('new', 'role::a on n.json'), '{}')
    expect([results.added, results.failures.size]).to eq([[], 1])
  end

  it 'keeps both failures if the new version does not compile either' do
    File.write(results.path('old', 'role::a on n.failed'), missing_class('role::a'))
    File.write(results.path('new', 'role::a on n.failed'), 'broken')
    File.write(results.path('new', 'role::a on n.json'), '{}')
    expect([results.added, results.failures.size]).to eq([[], 2])
  end

  describe 'a file source that is missing' do
    let(:files) { "File[/x]: puppet:///modules/m/x\nFile[/y]: puppet:///modules/m/y" }

    def missing_source(side)
      report('a on n' => [])
      File.write(results.path(side, 'a on n.missing'), "#{files}\n")
      results.write_reports
    end

    it 'is a failure of the new version' do
      missing_source('new')
      expect(results.failures).to eq([{ 'catalog' => 'a on n', 'side' => 'new', 'message' => files }])
      expect(results.to_h).to include('complete' => false, 'compared' => 1)
    end

    it 'is no failure of the old version' do
      missing_source('old')
      expect(results.to_h).to include('complete' => true, 'failures' => [])
    end

    it 'is listed with every file indented' do
      missing_source('new')
      expect(results.problems).to eq(["a on n has a file source that is missing from HEAD:\n  " \
                                      "#{files.sub("\n", "\n  ")}"])
    end

    it 'does not make the comparison incomplete in Markdown' do
      missing_source('new')
      expect(markdown).to include('compared catalogs changed.**',
                                  '**a on n** has a file source that is missing from HEAD:')
      expect(markdown).not_to include('incomplete')
    end

    it 'fails the JUnit test' do
      missing_source('new')
      failure = junit.elements["testcase[@name='a on n']/failure"]
      expect(failure.attributes['message']).to eq('has a file source that is missing from HEAD')
      expect(failure.text).to include('File[/y]: puppet:///modules/m/y')
    end
  end

  describe 'options that take something out of the comparison' do
    let(:results) do
      options = { 'exclude_classes' => true, 'exclude_defined_resources' => true,
                  'exclude_resource_types' => 'Notify,Concat::Fragment', 'ignore_parameters' => 'alias', }
      described_class.new(@dir, { 'old' => 'main', 'new' => 'HEAD' }, {}).tap(&:clear).tap do |results|
        results.diff_options = options
      end
    end

    it 'says what was left out' do
      expect(results.left_out).to eq('Left out of the comparison: classes; resources of types with :: in the name; ' \
                                     'resources of type Notify, Concat::Fragment; the parameters alias')
    end

    it 'says so in Markdown and keeps the options in the summary' do
      report('a on n' => [])
      results.write_reports
      expect(markdown).to include("changed.**\n\nLeft out of the comparison: classes;")
      expect(results.to_h['diff_options']).to include('exclude_classes' => true, 'ignore_parameters' => 'alias')
    end
  end

  it 'says nothing about the comparison if nothing was left out' do
    report('a on n' => [])
    results.write_reports
    expect([results.left_out, results.to_h['diff_options']]).to eq([nil, {}])
    expect(markdown).not_to include('Left out')
  end

  describe 'the exit code' do
    def exit_code(fail_on_changes:, changed:)
      report('a on n' => changed ? ['file[1]'] : [])
      report = JSON.parse(File.read(results.path('report.json'))).merge('with_changes' => changed ? 1 : 0)
      File.write(results.path('report.json'), JSON.generate(report))
      results.fail_on_changes = fail_on_changes
      results.exit_code
    end

    it 'is 0 for changes that nobody asked to fail' do
      expect(exit_code(fail_on_changes: nil, changed: true)).to eq(0)
    end

    it 'is 2 for changes with --fail_on_changes' do
      expect(exit_code(fail_on_changes: true, changed: true)).to eq(2)
    end

    it 'is 0 without changes' do
      expect(exit_code(fail_on_changes: true, changed: false)).to eq(0)
    end

    it 'is 2 for a new catalog with --fail_on_changes' do
      File.write(results.path('old', 'role::a on n.failed'), missing_class('role::a'))
      File.write(results.path('new', 'role::a on n.json'), '{}')
      results.fail_on_changes = true
      expect(results.exit_code).to eq(2)
    end

    it 'is 1 for a problem, also with changes' do
      report('a on n' => ['file[1]'])
      File.write(results.path('new', 'a on n.failed'), 'broken')
      results.fail_on_changes = true
      expect(results.exit_code).to eq(1)
    end
  end

  it 'fails the JUnit tests of changed and new catalogs with --fail_on_changes' do
    report('a on n' => ['file[1]'], 'c on n' => [])
    File.write(results.path('old', 'role::b on n.failed'), missing_class('role::b'))
    File.write(results.path('new', 'role::b on n.json'), '{}')
    results.fail_on_changes = true
    results.write_reports
    messages = junit.get_elements('testcase').to_h do |test|
      [test.attributes['name'], test.elements['failure']&.attributes&.[]('message')]
    end
    expect(messages).to eq('a on n' => '1 change', 'c on n' => nil, 'role::b on n' => 'new')
    expect(junit.attributes['failures']).to eq('2')
  end

  it 'keeps Markdown within the limit of GitHub and says what is missing' do
    report((1..400).to_h { |n| ["a on #{n}", (1..150).map { |i| "file[/a/long/path/to/a/file/#{i}]" }] })
    results.write_reports
    expect(markdown.bytesize).to be < 1_000_000
    expect(markdown).to match(/^\d+ more are left out because the report is too long/)
  end

  it 'shows short diffs without a click' do
    report('a on n' => ['file[1]'], 'b on n' => ['file[2]'])
    results.write_reports
    expect(markdown.scan(/<details.*?>/)).to eq(['<details open>', '<details open>'])
  end

  it 'folds the diffs if they are long together' do
    report('a on n' => (1..60).map { |i| "file[#{i}]" }, 'b on n' => (1..60).map { |i| "file[#{i}]" })
    results.write_reports
    expect(markdown.scan(/<details.*?>/)).to eq(['<details>', '<details>'])
  end

  it 'names the commit that a merge commit merges' do
    report('a on n' => [])
    results.commits = { 'old' => 'a' * 40, 'new' => 'b' * 40 }
    results.merged = 'c' * 40
    results.write_reports
    expect(markdown).to include('From `main` (aaaaaaa) to `HEAD` (bbbbbbb, which merges ccccccc)')
  end

  it 'shortens one long diff' do
    report('a on n' => (1..500).map { |i| "file[#{i}]" })
    results.write_reports
    expect(markdown).to include('  300 more lines in report.json')
  end

  it 'does not let a message end its code block' do
    fail_with("before\n```\n# after")
    expect(markdown).to include("````\nbefore\n```\n# after\n````")
  end

  it 'writes valid XML for markup, colors and control characters' do
    fail_with("\e[31m<b> & \"x\"\e[0m \u0000é")
    expect(junit.elements['testcase/failure'].text).to include('<b> & "x" é')
  end
end
