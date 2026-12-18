# frozen_string_literal: true

require 'onceover/catalog_diff/runner'

class Onceover
  class CLI
    class Run
      # `onceover run catalog_diff`
      class CatalogDiff
        def self.command
          @command ||= Cri::Command.define do
            name 'catalog_diff'
            usage 'catalog_diff --from REF [--to REF]'
            summary 'Shows how catalogs differ between two versions of the control repo'
            description <<~DESCRIPTION
              Compiles the test matrix in onceover.yaml from two branches, tags or commits and
              compares the catalogs with Catalog Diff. Both sides use the spec directory of the
              working copy, so they get the same factsets and test settings. Exits 1 if a
              catalog does not compile.
            DESCRIPTION

            required nil, :from, 'Branch, tag or commit to compare from'
            required nil, :to, 'Branch, tag or commit to compare to', default: 'HEAD'
            required nil, :output,
                     'Directory for the catalogs, logs and JSON report. Defaults to .onceover/catalog_diff'
            required nil, :catalog_diff, 'Path to the puppet-catalog_diff module. Defaults to the one in the Gemfile'
            flag nil, :auto_vendored, 'Add the modules that come with the agent package, like onceover run spec'
            flag nil, :fail_on_changes, 'Exit 2 if a catalog changed or is new'
            flag nil, :exclude_classes, 'Leave classes out of the comparison'
            flag nil, :exclude_defined_resources, 'Leave resources of types with :: in the name out of the comparison'
            required nil, :exclude_resource_types, 'Resource types to leave out of the comparison, separated by commas'
            required nil, :ignore_parameters, 'Parameters to leave out of the comparison, separated by commas'

            run do |opts, _args, _cmd|
              exit Onceover::CatalogDiff::Runner.new(opts).run
            rescue Onceover::CatalogDiff::Error => e
              abort "Error: #{e.message}"
            end
          end
        end
      end
    end
  end
end

Onceover::CLI::Run.command.add_command(Onceover::CLI::Run::CatalogDiff.command)
