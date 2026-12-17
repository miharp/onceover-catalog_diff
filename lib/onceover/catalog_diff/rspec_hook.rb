# frozen_string_literal: true

# Loaded into the rspec process of `onceover run spec` with --require. Saves the
# catalog of every class and node as JSON, and the error if its test fails.

require 'json'
require_relative 'catalog_data'

class Onceover
  # Saves the catalogs of onceover's tests.
  module CatalogDiff
    def self.save(group, example)
      # The names onceover gives its tests: describe "<class>", context "using fact set <node>".
      node = group.class.description[/\Ausing fact set (.+)\z/, 1]
      return unless node && group.respond_to?(:catalogue)

      path = File.join(ENV.fetch('ONCEOVER_CATALOG_DIFF_DIR'), "#{group.class.top_level_description} on #{node}")
      # A catalog can also compile and still fail the test, for example with a dependency cycle.
      File.write("#{path}.failed", example.exception.message) if example.exception
      module_path = RSpec.configuration.module_path.split(File::PATH_SEPARATOR)
      File.write("#{path}.json", JSON.generate(CatalogData.new(group.catalogue, module_path).to_h))
    rescue StandardError => e
      File.write("#{path}.failed", e.message) unless File.exist?("#{path}.failed")
    end
  end
end

RSpec.configure do |config|
  # A hook added here runs before the global after hooks. rspec-puppet uses one of those to
  # drop the catalog, and it can't be compiled again in the same way after that.
  config.on_example_group_definition do |group|
    group.after { |example| Onceover::CatalogDiff.save(self, example) }
  end
end
