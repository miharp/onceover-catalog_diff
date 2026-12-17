# frozen_string_literal: true

require 'digest'
require 'json'

class Onceover
  module CatalogDiff
    # Turns a compiled catalog into data that Catalog Diff can read from a file.
    class CatalogData
      # @param catalog [Puppet::Resource::Catalog]
      # @param module_path [Array<String>] where to look for files served from modules
      def initialize(catalog, module_path)
        @catalog = catalog
        @module_path = module_path
      end

      def to_h
        hash = Puppet.override(rich_data: true) { JSON.parse(JSON.generate(@catalog.to_data_hash)) }
        hash['resources'].each do |resource|
          parameters = resource['parameters'] || {}
          add_file_content(parameters) if resource['type'] == 'File'
          # Catalog Diff hides Sensitive values itself, but only in catalogs from a server.
          (resource.delete('sensitive_parameters') || []).each do |name|
            parameters[name] = "Sensitive [hash #{digest(parameters[name])}]" if parameters.key?(name)
          end
          resource['parameters'] = redact(parameters) if resource['parameters']
        end
        hash
      end

      private

      def redact(value)
        case value
        when Hash
          return "Sensitive [hash #{digest(value['__pvalue'])}]" if value['__ptype'] == 'Sensitive'

          value.transform_values { |child| redact(child) }
        when Array
          value.map { |child| redact(child) }
        else
          value
        end
      end

      def digest(value)
        Digest::SHA256.hexdigest(JSON.generate(value))
      end

      # A catalog only has the URL of a file served from a module, so an edit to that
      # file changes nothing in it. The modules are available here, so add the content.
      def add_file_content(parameters)
        return if parameters.key?('content')

        # Puppet uses the first source that exists.
        file = Array(parameters['source']).filter_map { |source| module_file(source) }.first
        return unless file
        # Without recurse, the agent creates the directory and none of its files.
        return if File.directory?(file) && [nil, false, 'false'].include?(parameters['recurse'])

        parameters['content'] = content_of(file)
      end

      def module_file(source)
        name, path = source.to_s.match(%r{\Apuppet://[^/]*/modules/([^/]+)/(.+)\z})&.captures
        return unless name

        # Puppet uses the first module with that name, even if the file isn't in it.
        directory = @module_path.map { |dir| File.join(dir, name) }.find { |dir| File.directory?(dir) }
        file = File.join(directory, 'files', path) if directory
        file if file && File.exist?(file)
      end

      def content_of(file)
        return listing(file) if File.directory?(file)

        text = File.read(file, encoding: 'UTF-8')
        (text.valid_encoding? && !text.include?("\0")) ? text : "Binary file [sha256 #{Digest::SHA256.file(file).hexdigest}]"
      end

      def listing(directory)
        files = Dir.glob('**/*', File::FNM_DOTMATCH, base: directory).select { |entry| File.file?(File.join(directory, entry)) }
        files.sort.map { |entry| "#{Digest::SHA256.file(File.join(directory, entry)).hexdigest}  #{entry}\n" }.join
      end
    end
  end
end
