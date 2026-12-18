# frozen_string_literal: true

class Onceover
  module CatalogDiff
    # A JUnit report with one test per catalog. Differences are failures only with --fail_on_changes.
    class JUnit
      def initialize(results)
        @results = results
        @changes = results.changes
        @added = results.added.zip(results.notes).to_h
      end

      def to_s
        failures = @results.failures.group_by { |failure| failure['catalog'] }
        names = @results.expected.sort
        failed = names.count { |name| failures.key?(name) || unwanted(name) }
        cases = names.map { |name| test_case(name, failures.fetch(name, [])) }
        errors = @results.errors.map { |error| error_case(error) }
        <<~XML
          <?xml version="1.0" encoding="UTF-8"?>
          <testsuite name="catalog_diff" tests="#{cases.size + errors.size}" failures="#{failed}" errors="#{errors.size}" skipped="0">
          #{(cases + errors).join("\n")}
          </testsuite>
        XML
      end

      private

      def test_case(name, failures)
        output = @added[name] || @changes[name]&.to_diff.to_a.join("\n")
        # An unwanted difference is the failure itself, so it isn't repeated as output.
        return tag(name, element('failure', unwanted(name), output)) if failures.empty? && unwanted(name)

        content = failures.any? ? failure(failures) : ''
        content += "<system-out>#{text(output)}</system-out>" unless output.empty?
        tag(failures.any? ? name : title(name), content)
      end

      # CI systems list only the names, so a changed catalog must stand out there.
      # A failed one keeps its plain name, because they use it to recognize a failure they know.
      def title(name)
        difference(name) ? "#{name} (#{difference(name)})" : name
      end

      # @return [String, nil] how the catalog differs between the versions
      def difference(name)
        return 'new' if @added.key?(name)

        count = @changes[name]&.count.to_i
        "#{count} #{(count == 1) ? 'change' : 'changes'}" if count.positive?
      end

      # @return [String, nil] the difference, if it makes the test fail
      def unwanted(name)
        difference(name) if @results.fail_on_changes
      end

      # A test has at most one failure, also if neither version compiles.
      def failure(failures)
        titles = failures.map { |failure| @results.describe(failure) }
        bodies = failures.zip(titles).map { |failure, title| "#{title}\n#{failure['message']}" }
        element('failure', titles.join(', '), bodies.join("\n\n"))
      end

      def error_case(error)
        tag('onceover run catalog_diff', element('error', error.lines.first.to_s.strip, error))
      end

      def tag(name, content)
        %(<testcase classname="catalog_diff" name=#{attribute(name)}>#{content}</testcase>)
      end

      def element(name, message, body)
        "<#{name} message=#{attribute(message)}>#{text(body)}</#{name}>"
      end

      def attribute(value)
        clean(value).encode(xml: :attr)
      end

      def text(value)
        clean(value).encode(xml: :text)
      end

      # XML doesn't allow most control characters, such as those of terminal colors.
      def clean(value)
        value.encode('UTF-8').scrub.gsub(/\e\[[\d;]*m/, '').gsub(/[^\t\n\r -퟿-�\u{10000}-\u{10FFFF}]/, '')
      end
    end
  end
end
