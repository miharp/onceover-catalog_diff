# frozen_string_literal: true

source 'https://rubygems.org'

gemspec

gem 'openvox', "~> #{ENV.fetch('OPENVOX_GEM_VERSION', '8.0')}"
# Catalog Diff is a module without a gemspec. Bundler accepts that if the version is given.
gem 'puppet-catalog_diff', '5.0.0', git: 'https://github.com/voxpupuli/puppet-catalog_diff', tag: 'v5.0.0',
                                    require: false
