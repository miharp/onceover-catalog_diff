# frozen_string_literal: true

require 'fileutils'
require 'json'
require 'onceover/catalog_diff/changes'
require 'onceover/catalog_diff/junit'
require 'onceover/catalog_diff/markdown'

class Onceover
  module CatalogDiff
    # The output directory: what was expected, what was compiled and what was compared.
    class Results
      SIDES = %w[old new].freeze
      REPORTS = %w[summary.json summary.md junit.xml].freeze
      # Where onceover deploys the control repo. It is a temporary directory, so only the rest of a path is useful.
      DEPLOYED = %r{/[^\s:]*/control-repo/\.onceover/etc/puppetlabs/code/environments/production/}

      # Problems that aren't about one catalog
      attr_reader :errors
      # Whether a changed or new catalog is to fail the run
      attr_accessor :fail_on_changes
      # The commit that the new version merges, if it is a merge commit
      attr_accessor :merged
      attr_writer :commits, :diff_options

      def initialize(directory, refs, filters)
        @directory = directory
        @refs = refs
        @filters = filters
        @diff_options = {}
        @commits = {}
        @errors = []
      end

      # Old results must never look like the result of this run.
      def clear
        FileUtils.rm_rf([*SIDES, 'old.log', 'new.log', 'report.json', *REPORTS].map { |name| path(name) })
        SIDES.each { |side| FileUtils.mkdir_p(path(side)) }
      end

      def path(*names)
        File.join(@directory, *names)
      end

      def log(side)
        path("#{side}.log")
      end

      # @return [Array<String>] the catalogs saved from this side, also if their test failed
      def compiled(side)
        names(side, 'json')
      end

      def failed(side)
        names(side, 'failed')
      end

      def comparable?
        compiled('old').intersect?(compiled('new'))
      end

      # A class that the new version adds can't compile from the old one. That is no
      # problem with either version, and there is nothing to compare it with.
      # @return [Array<String>] the catalogs of such classes
      def added
        ((failed('old') & compiled('new')) - failed('new')).select do |name|
          tested = Regexp.escape(name.split(' on ', 2).first)
          message('old', name).match?(/Could not find class (::)?#{tested}( |$)/)
        end
      end

      def failures
        compile_failures + missing_sources
      end

      # A file whose sources are in no module fails on the agent, although its catalog
      # compiles. Only the new version counts, because that is the one to be deployed.
      def missing_sources
        names('new', 'missing').map do |name|
          { 'catalog' => name, 'side' => 'new', 'message' => read(path('new', "#{name}.missing")).strip }
        end
      end

      # Whether every expected catalog that isn't new was compiled from both versions
      def every_catalog_compiled?
        errors.empty? && compile_failures.empty?
      end

      def describe(failure)
        ref = @refs[failure['side']]
        return "has a file source that is missing from #{ref}" if missing_sources.include?(failure)

        "does not compile from #{ref}"
      end

      def problems
        failures.map do |failure|
          "#{failure['catalog']} #{describe(failure)}:\n  #{failure['message'].gsub("\n", "\n  ")}"
        end + errors
      end

      # A problem counts more than a difference, because a run with a problem may not
      # have compared everything.
      # @return [Integer] 1 for a problem, 2 for a changed or new catalog if that was asked for
      def exit_code
        return 1 unless failures.empty? && errors.empty?

        (fail_on_changes && (report['with_changes'].to_i.positive? || added.any?)) ? 2 : 0
      end

      # A report that hides changes must say so.
      # @return [String, nil] what the exclude and ignore options take out of the comparison
      def left_out
        parts = []
        parts << 'classes' if @diff_options['exclude_classes']
        parts << 'resources of types with :: in the name' if @diff_options['exclude_defined_resources']
        labels = { 'exclude_resource_types' => 'resources of type', 'ignore_parameters' => 'the parameters' }
        labels.each do |name, label|
          parts << "#{label} #{@diff_options[name].split(',').join(', ')}" if @diff_options[name]
        end
        "Left out of the comparison: #{parts.join('; ')}" if parts.any?
      end

      def notes
        added.map { |name| "#{name} is new: #{@refs['old']} doesn't have its class" }
      end

      # @return [Hash{String => Changes}] the compared catalogs
      def changes
        report.select { |_name, entry| entry.is_a?(Hash) }.transform_values { |entry| Changes.new(entry) }
      end

      def to_h
        {
          'complete' => failures.empty? && errors.empty?,
          **SIDES.to_h { |side| [side, { 'ref' => @refs[side], 'commit' => @commits[side] }] },
          'filters' => @filters,
          'diff_options' => @diff_options,
          'expected' => expected.size,
          'compared' => report.fetch('total_nodes', 0),
          'changed' => report['with_changes'],
          'added' => added,
          'failures' => failures,
          'errors' => errors,
        }
      end

      def write_reports
        File.write(path('summary.json'), "#{JSON.pretty_generate(to_h)}\n")
        File.write(path('summary.md'), Markdown.new(self).to_s)
        File.write(path('junit.xml'), JUnit.new(self).to_s)
      end

      # What onceover was going to compile from either side. The list is written before
      # the first catalog, so it also has those that are missing from both.
      def expected
        SIDES.flat_map do |side|
          file = path(side, 'expected')
          (File.exist?(file) ? File.readlines(file, chomp: true) : []) + compiled(side) + failed(side)
        end.uniq
      end

      private

      # Catalog Diff skips a catalog that exists on one side only, so list those here.
      def compile_failures
        new = added
        all_failures.reject { |failure| failure['side'] == 'old' && new.include?(failure['catalog']) }
      end

      def all_failures
        SIDES.flat_map do |side|
          failed = failed(side).map do |name|
            { 'catalog' => name, 'side' => side, 'message' => message(side, name) }
          end
          missing = (expected - compiled(side) - failed(side)).map do |name|
            { 'catalog' => name, 'side' => side, 'message' => "not compiled, see #{log(side)}" }
          end
          failed + missing
        end
      end

      def report
        file = path('report.json')
        File.exist?(file) ? JSON.parse(read(file)) : {}
      end

      def message(side, name)
        read(path(side, "#{name}.failed")).strip.gsub(DEPLOYED, '')
      end

      # The locale of a CI job is often not UTF-8.
      def read(file)
        File.read(file, encoding: 'UTF-8').scrub
      end

      def names(side, extension)
        Dir.glob("*.#{extension}", base: path(side)).map { |file| file.delete_suffix(".#{extension}") }.sort
      end
    end
  end
end
