# frozen_string_literal: true

Gem::Specification.new do |s|
  s.name                  = 'onceover-catalog_diff'
  s.version               = '0.1.0'
  s.licenses              = ['Apache-2.0']
  s.summary               = 'Show how catalogs differ between two versions of a control repo'
  s.description           = <<~DESC
    An onceover plugin. It compiles the onceover test matrix from two branches, tags
    or commits and compares the catalogs with voxpupuli/puppet-catalog_diff.
  DESC
  s.authors               = ['Michael Harp']
  s.files                 = Dir['lib/**/*.rb'] + %w[LICENSE README.md]
  s.homepage              = 'https://github.com/miharp/onceover-catalog_diff'
  s.metadata              = { 'source_code_uri' => s.homepage, 'rubygems_mfa_required' => 'true' }
  s.required_ruby_version = '>= 3.2', '< 5'

  s.add_dependency 'onceover', '>= 6.0', '< 7'
  s.add_development_dependency 'rake', '~> 13.0'
  s.add_development_dependency 'rexml', '~> 3.3'
  s.add_development_dependency 'rspec', '~> 3.13'
  s.add_development_dependency 'voxpupuli-rubocop', '~> 5.1'
end
