# frozen_string_literal: true

require 'fileutils'
require 'onceover/controlrepo'
require 'open3'
require 'shellwords'
require 'tmpdir'

class Onceover
  module CatalogDiff
    class Error < StandardError; end

    # Compiles both versions of the control repo with onceover and compares the catalogs.
    class Runner
      HOOK = File.expand_path('rspec_hook.rb', __dir__)
      FACE = 'lib/puppet/face/catalog/diff.rb'
      # onceover options that name files. The two versions are compiled in temporary
      # directories, where these would silently point to the wrong place.
      UNSUPPORTED = %i[environmentpath puppetfile environment_conf facts_dir spec_dir facts_files nodeset_file tempdir
                       manifest onceover_yaml].freeze

      def initialize(opts)
        raise Error, '--from is required' unless opts[:from]

        unsupported = UNSUPPORTED.select { |name| opts[name] }
        raise Error, "not supported by catalog_diff: --#{unsupported.join(', --')}" if unsupported.any?

        @opts = opts
        @module = find_module
        repo = Onceover::Controlrepo.new(opts.dup)
        @root = File.realpath(repo.root)
        @output = File.expand_path(opts[:output] || File.join(@root, '.onceover/catalog_diff'))
        @run_errors = []
        @refs = { 'old' => opts[:from], 'new' => opts[:to] || 'HEAD' }
      end

      # @return [Integer] the exit code
      def run
        # An old report must never look like the result of this run.
        FileUtils.rm_rf([*@refs.keys, 'report.json'].map { |name| File.join(@output, name) })
        commits = @refs.transform_values { |ref| commit(ref) }
        # One after the other, because both fetch modules into the same r10k cache.
        commits.each { |side, sha| compile(side, sha) }

        problems = find_problems
        puts problems, '' if problems.any?
        compare if names('old', 'json').intersect?(names('new', 'json'))
        problems.empty? ? 0 : 1
      end

      private

      def find_module
        path = @opts[:catalog_diff] || Gem.loaded_specs['puppet-catalog_diff']&.full_gem_path
        raise Error, 'Catalog Diff not found. Add puppet-catalog_diff to the Gemfile or use --catalog_diff' unless path
        raise Error, "no Catalog Diff module in #{path}" unless File.exist?(File.join(path, FACE))

        File.expand_path(path)
      end

      def commit(ref)
        execute('git', '-C', @root, 'rev-parse', '--verify', '--quiet', "#{ref}^{commit}")
      rescue Error
        raise Error, "#{ref} is not a branch, tag or commit in #{@root}"
      end

      def compile(side, sha)
        warn "Compiling catalogs from #{@refs[side]} (#{sha[0, 7]})"
        catalogs = File.join(@output, side)
        FileUtils.mkdir_p(catalogs)

        Dir.mktmpdir('onceover-catalog_diff-') do |tmp|
          dir = File.join(tmp, 'control-repo')
          export(sha, dir, File.join(tmp, 'index'))
          FileUtils.rm_rf(File.join(dir, 'spec'))
          FileUtils.cp_r(File.join(@root, 'spec'), dir)

          log, status = Open3.capture2e(compile_environment(catalogs), *compile_command, chdir: dir)
          File.write(log_file(side), log)
          raise Error, "onceover compiled nothing from #{@refs[side]}, see #{log_file(side)}" if Dir.empty?(catalogs)

          # Not about one catalog, for example an error in a hook.
          failed = !status.success? && names(side, 'failed').empty?
          @run_errors << "onceover failed for #{@refs[side]}, see #{log_file(side)}" if failed
        end
      end

      # Like git checkout into another directory, without touching the working copy or
      # its index. git archive would leave out files marked export-ignore.
      def export(sha, dir, index)
        FileUtils.mkdir_p(dir)
        prefix = execute('git', '-C', @root, 'rev-parse', '--show-prefix')
        git_dir = execute('git', '-C', @root, 'rev-parse', '--absolute-git-dir')
        git = ['git', "--git-dir=#{git_dir}", "--work-tree=#{dir}"]
        env = { 'GIT_INDEX_FILE' => index }
        execute(env, *git, 'read-tree', "#{sha}:#{prefix}", chdir: dir)
        execute(env, *git, 'checkout-index', '--all', chdir: dir)
      end

      def compile_environment(catalogs)
        {
          'ONCEOVER_CATALOG_DIFF_DIR' => catalogs,
          'CI_SPEC_OPTIONS' => "#{ENV.fetch('CI_SPEC_OPTIONS', nil)} --require #{Shellwords.escape(HOOK)}",
        }
      end

      def compile_command
        command = %w[onceover run spec]
        %i[classes nodes tags].each { |name| command.push("--#{name}", Array(@opts[name]).join(',')) if @opts[name] }
        %i[strict_variables auto_vendored].each { |name| command.push("--#{name}") if @opts[name] }
        command
      end

      # Catalog Diff skips a catalog that exists on one side only, so report those here.
      def find_problems
        failed = @refs.flat_map do |side, ref|
          names(side, 'failed').map do |name|
            "#{name} does not compile from #{ref}:\n  #{File.read(File.join(@output, side, "#{name}.failed")).strip}"
          end
        end
        seen = @refs.to_h { |side, _ref| [side, names(side, 'json') | names(side, 'failed')] }
        missing = @refs.flat_map do |side, ref|
          (seen.values.flatten.uniq - seen[side]).map do |name|
            "#{name} was not compiled from #{ref}, see #{log_file(side)}"
          end
        end
        failed + missing + @run_errors
      end

      def names(side, extension)
        Dir.glob("*.#{extension}", base: File.join(@output, side)).map do |file|
          file.delete_suffix(".#{extension}")
        end.sort
      end

      def log_file(side)
        File.join(@output, "#{side}.log")
      end

      def compare
        Dir.mktmpdir do |dir|
          env = { 'RUBYLIB' => [File.join(@module, 'lib'), ENV.fetch('RUBYLIB', nil)].compact.join(File::PATH_SEPARATOR) }
          puts execute(
            env, 'puppet', 'catalog', 'diff', File.join(@output, 'old'), File.join(@output, 'new'),
            '--show_resource_diff', '--content_diff', '--output_report', File.join(@output, 'report.json'),
            '--color', 'false', '--confdir', dir, '--vardir', dir
          )
        end
      end

      def execute(*command, **)
        output, errors, status = Open3.capture3(*command, **)
        raise Error, "#{command.grep(String).first(3).join(' ')} failed:\n#{errors}#{output}" unless status.success?

        output.strip
      end
    end
  end
end
