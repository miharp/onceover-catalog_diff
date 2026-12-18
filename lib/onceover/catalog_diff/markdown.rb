# frozen_string_literal: true

require 'cgi/escape'

class Onceover
  module CatalogDiff
    # A report for people who review the change, for example in a GitHub job summary.
    class Markdown
      # GitHub rejects a job summary of more than 1 MiB, and shows nothing of it.
      MAX_BYTES = 500_000
      MAX_LINES = 200

      def initialize(results)
        @results = results
      end

      def to_s
        @size = 0
        @omitted = 0
        sections = [header, *problems, added, table, *details].compact
        if @omitted.positive?
          sections << "#{@omitted} more are left out because the report is too long. " \
                      'See `summary.json` and `report.json`.'
        end
        "#{sections.join("\n\n")}\n"
      end

      private

      def header
        summary = @results.to_h
        old, new = %w[old new].map do |side|
          "`#{summary[side]['ref']}` (#{summary[side]['commit'].to_s[0, 7]})".sub(' ()', '')
        end
        status = "**#{summary['changed'] || 0} of #{summary['compared']} compared catalogs changed.**"
        unless @results.every_catalog_compiled?
          status = "**This comparison is incomplete:** #{summary['compared']} of #{summary['expected']} catalogs " \
                   "were compared, and #{summary['changed'] || 0} of them changed."
        end
        # Without --from, there is only the error to report.
        versions = "From #{old} to #{new}" if summary['old']['ref']
        ['## Catalog changes', versions, status, @results.left_out&.then { |text| escape(text) }].compact.join("\n\n")
      end

      def problems
        blocks = @results.errors.map { |error| fence(error) }
        blocks += @results.failures.map do |failure|
          "**#{escape(failure['catalog'])}** #{escape(@results.describe(failure))}:\n\n#{fence(failure['message'])}"
        end
        blocks.any? ? ['### Problems', *limit(blocks)] : []
      end

      def added
        names = @results.added
        return if names.empty?

        old = @results.to_h['old']['ref']
        ['### New catalogs',
         "`#{old}` doesn't have these classes, so there is nothing to compare:",
         names.map { |name| "- #{escape(name)}" }.join("\n"),].join("\n\n")
      end

      def table
        return if changes.empty?

        rows = changes.map do |name, change|
          "| #{escape(name).gsub('|', '\|')} | #{change.changed.size} | #{change.added.size} | #{change.removed.size} |"
        end
        ['### Changed catalogs',
         "| Catalog | Changed | Added | Removed |\n|---|---|---|---|\n#{rows.join("\n")}",].join("\n\n")
      end

      def details
        limit(changes.map do |name, change|
          lines = change.to_diff
          if lines.size > MAX_LINES
            lines = lines.first(MAX_LINES) << "  #{lines.size - MAX_LINES} more lines in report.json"
          end
          "<details><summary>#{escape(name)}</summary>\n\n#{fence(lines.join("\n"), 'diff')}\n\n</details>"
        end)
      end

      # The catalogs with the most changes first
      def changes
        @changes ||= @results.changes.select { |_name, change| change.any? }.sort_by do |name, change|
          [-change.count, name]
        end
      end

      def limit(blocks)
        kept = blocks.take_while { |block| (@size += block.bytesize) < MAX_BYTES }
        @omitted += blocks.size - kept.size
        kept
      end

      # The fence must be longer than any in the text, or the text could end it.
      def fence(text, language = '')
        marks = '`' * [3, *text.scan(/`+/).map { |run| run.size + 1 }].max
        "#{marks}#{language}\n#{text}\n#{marks}"
      end

      def escape(text)
        CGI.escapeHTML(text)
      end
    end
  end
end
