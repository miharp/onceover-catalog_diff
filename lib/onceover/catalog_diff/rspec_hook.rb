# frozen_string_literal: true

# Loaded into the rspec process of `onceover run spec` with --require. Saves the
# catalog of every class and node as JSON, the error if its test fails, and the
# files whose source doesn't exist.

require 'json'
require_relative 'catalog_data'

class Onceover
  # Saves the catalogs of onceover's tests.
  module CatalogDiff
    DIRECTORY = ENV.fetch('ONCEOVER_CATALOG_DIFF_DIR')

    # The names onceover gives its tests: describe "<class>", context "using fact set <node>".
    def self.name_of(group)
      node = group.description[/\Ausing fact set (.+)\z/, 1]
      "#{group.top_level_description} on #{node}" if node
    end

    def self.save_expected
      groups = RSpec.world.example_groups.flat_map(&:descendants).select { |group| group.filtered_examples.any? }
      names = groups.filter_map { |group| name_of(group) }
      File.write(File.join(DIRECTORY, 'expected'), names.map { |name| "#{name}\n" }.join)
    end

    def self.save(group, example)
      name = name_of(group.class)
      return unless name && group.respond_to?(:catalogue)

      path = File.join(DIRECTORY, name)
      # A catalog can also compile and still fail the test, for example with a dependency cycle.
      File.write("#{path}.failed", example.exception.message) if example.exception
      module_path = RSpec.configuration.module_path.split(File::PATH_SEPARATOR)
      data = CatalogData.new(group.catalogue, module_path)
      File.write("#{path}.json", JSON.generate(data.to_h))
      File.write("#{path}.missing", data.missing.map { |file| "#{file}\n" }.join) if data.missing.any?
    rescue StandardError => e
      File.write("#{path}.failed", e.message) unless File.exist?("#{path}.failed")
    end
  end
end

RSpec.configure do |config|
  config.before(:suite) { Onceover::CatalogDiff.save_expected }

  # A hook added here runs before the global after hooks. rspec-puppet uses one of those to
  # drop the catalog, and it can't be compiled again in the same way after that.
  config.on_example_group_definition do |group|
    group.after { |example| Onceover::CatalogDiff.save(self, example) }
  end
end
