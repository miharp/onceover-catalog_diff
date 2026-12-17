# frozen_string_literal: true

require 'json'

class Onceover
  module CatalogDiff
    # What changed in one catalog, from its entry in Catalog Diff's report.
    class Changes
      def initialize(entry)
        @entry = entry
      end

      def any?
        count.positive?
      end

      # @return [Integer] the number of resources that differ
      def count
        (added + removed + changed).size
      end

      def added
        @entry['only_in_new'].sort
      end

      def removed
        @entry['only_in_old'].sort
      end

      def changed
        (@entry['params_in_old'].keys | @entry['params_in_new'].keys).sort
      end

      # @return [Array<String>] a diff with every changed value, one line each
      def to_diff
        removed.map { |id| "- #{reference(id)}" } +
          added.map { |id| "+ #{reference(id)}" } +
          changed.flat_map { |id| ["  #{reference(id)}", *parameters(id)] }
      end

      private

      # package[httpd] => Package[httpd]
      def reference(id)
        type, title = id.split('[', 2)
        "#{type.split('::').map(&:capitalize).join('::')}[#{title}"
      end

      def parameters(id)
        old, new = %w[params_in_old params_in_new].map { |key| @entry[key].fetch(id, {}) }
        content = @entry['content_differences'][id]
        return values('', old, new) unless content

        # The first two lines have the names of temporary files.
        values('', old.except('content'), new.except('content')) + content.lines(chomp: true).drop(2)
      end

      def values(name, old, new)
        return [] if old == new

        if old.is_a?(Hash) && new.is_a?(Hash)
          return (old.keys | new.keys).sort.flat_map do |key|
            path = name.empty? ? key : "#{name}.#{key}"
            next values(path, old[key], new[key]) if old.key?(key) && new.key?(key)

            old.key?(key) ? line('-', path, old[key]) : line('+', path, new[key])
          end
        end
        return elements(name, old, new) if old.is_a?(Array) && new.is_a?(Array)

        line('-', name, old) + line('+', name, new)
      end

      def elements(name, old, new)
        # Only the order or the number of equal elements differs.
        return line('-', name, old) + line('+', name, new) if (old - new).empty? && (new - old).empty?

        (old - new).flat_map { |value| line('-', "#{name}[]", value) } +
          (new - old).flat_map { |value| line('+', "#{name}[]", value) }
      end

      def line(sign, name, value)
        ["#{sign}   #{name}: #{(value.is_a?(String) && !value.include?("\n")) ? value : JSON.generate(value)}"]
      end
    end
  end
end
