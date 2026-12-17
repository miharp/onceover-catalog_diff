# frozen_string_literal: true

# Loaded into the rspec process of `onceover run spec` with --require. Saves the
# catalog of every class and node as JSON, or the error if it does not compile.

require 'json'
require_relative 'catalog_data'

RSpec.configure do |config|
  config.after do |example|
    # The names onceover gives its tests: describe "<class>", context "using fact set <node>".
    node = self.class.description[/\Ausing fact set (.+)\z/, 1]
    next unless node && respond_to?(:catalogue)

    path = File.join(ENV.fetch('ONCEOVER_CATALOG_DIFF_DIR'), "#{self.class.top_level_description} on #{node}")
    begin
      module_path = RSpec.configuration.module_path.split(File::PATH_SEPARATOR)
      File.write("#{path}.json", JSON.generate(Onceover::CatalogDiff::CatalogData.new(catalogue, module_path).to_h))
    rescue StandardError => e
      File.write("#{path}.failed", (example.exception || e).message)
    end
  end
end
