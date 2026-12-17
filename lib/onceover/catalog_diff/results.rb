# frozen_string_literal: true

require 'fileutils'
require 'json'

class Onceover
  module CatalogDiff
    # The output directory: what was expected, what was compiled and what was compared.
    class Results
      SIDES = %w[old new].freeze

      # Problems that aren't about one catalog
      attr_reader :errors
      attr_writer :commits

      def initialize(directory, refs, filters)
        @directory = directory
        @refs = refs
        @filters = filters
        @commits = {}
        @errors = []
      end

      # Old results must never look like the result of this run.
      def clear
        FileUtils.rm_rf([*SIDES, 'old.log', 'new.log', 'report.json', 'summary.json'].map { |name| path(name) })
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

      # Catalog Diff skips a catalog that exists on one side only, so list those here.
      def failures
        SIDES.flat_map do |side|
          failed = failed(side).map do |name|
            { 'catalog' => name, 'side' => side, 'message' => File.read(path(side, "#{name}.failed")).strip }
          end
          missing = (expected - compiled(side) - failed(side)).map do |name|
            { 'catalog' => name, 'side' => side, 'message' => "not compiled, see #{log(side)}" }
          end
          failed + missing
        end
      end

      def problems
        failures.map do |failure|
          "#{failure['catalog']} does not compile from #{@refs[failure['side']]}:\n  #{failure['message']}"
        end + errors
      end

      def to_h
        report = File.exist?(path('report.json')) ? JSON.parse(File.read(path('report.json'))) : {}
        {
          'complete' => failures.empty? && errors.empty?,
          **SIDES.to_h { |side| [side, { 'ref' => @refs[side], 'commit' => @commits[side] }] },
          'filters' => @filters,
          'expected' => expected.size,
          'compared' => report.fetch('total_nodes', 0),
          'changed' => report['with_changes'],
          'failures' => failures,
          'errors' => errors,
        }
      end

      def write_summary
        File.write(path('summary.json'), "#{JSON.pretty_generate(to_h)}\n")
      end

      private

      # What onceover was going to compile from either side. The list is written before
      # the first catalog, so it also has those that are missing from both.
      def expected
        SIDES.flat_map do |side|
          file = path(side, 'expected')
          (File.exist?(file) ? File.readlines(file, chomp: true) : []) + compiled(side) + failed(side)
        end.uniq
      end

      def names(side, extension)
        Dir.glob("*.#{extension}", base: path(side)).map { |file| file.delete_suffix(".#{extension}") }.sort
      end
    end
  end
end
