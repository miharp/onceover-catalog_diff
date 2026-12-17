# frozen_string_literal: true

require 'onceover/catalog_diff/changes'

RSpec.describe Onceover::CatalogDiff::Changes do
  def diff(old, new, content: {})
    described_class.new(
      'only_in_old' => [], 'only_in_new' => [], 'content_differences' => content,
      'params_in_old' => { 'role::rule[x]' => old }, 'params_in_new' => { 'role::rule[x]' => new }
    ).to_diff.drop(1)
  end

  it 'lists removed, added and changed resources' do
    changes = described_class.new(
      'only_in_old' => ['file[/a]'], 'only_in_new' => ['role::rule[b]'], 'content_differences' => {},
      'params_in_old' => { 'package[c]' => { 'ensure' => '1' } },
      'params_in_new' => { 'package[c]' => { 'ensure' => '2' } }
    )
    expect(changes.to_diff).to eq(['- File[/a]', '+ Role::Rule[b]', '  Package[c]', '-   ensure: 1', '+   ensure: 2'])
  end

  it 'shows a parameter that only one version sets' do
    expect(diff({ 'a' => 1 }, { 'b' => true })).to eq(['-   a: 1', '+   b: true'])
  end

  it 'shows only the changed values of a hash' do
    old = { 'settings' => { 'port' => 80, 'tls' => { 'on' => false, 'key' => 'k' } } }
    new = { 'settings' => { 'port' => 80, 'tls' => { 'on' => true, 'key' => 'k' } } }
    expect(diff(old, new)).to eq(['-   settings.tls.on: false', '+   settings.tls.on: true'])
  end

  it 'shows only the changed elements of an array' do
    expect(diff({ 'a' => %w[x y] }, { 'a' => %w[x z] })).to eq(['-   a[]: y', '+   a[]: z'])
  end

  it 'shows both arrays if only the order changed' do
    expect(diff({ 'a' => %w[x y] }, { 'a' => %w[y x] })).to eq(['-   a: ["x","y"]', '+   a: ["y","x"]'])
  end

  it 'keeps a value with several lines on one line' do
    expect(diff({ 'a' => "x\ny" }, { 'a' => 'z' })).to eq(['-   a: "x\ny"', '+   a: z'])
  end

  it 'shows a diff of the content instead of both texts' do
    content = { 'role::rule[x]' => "--- /tmp/1\n+++ /tmp/2\n@@ -1 +1 @@\n-x\n+y\n" }
    expect(diff({ 'content' => 'x' }, { 'content' => 'y' }, content: content)).to eq(['@@ -1 +1 @@', '-x', '+y'])
  end
end
