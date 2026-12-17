# frozen_string_literal: true

require 'fileutils'
require 'onceover/catalog_diff/results'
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
        @refs = { 'old' => opts[:from], 'new' => opts[:to] || 'HEAD' }
        output = File.expand_path(opts[:output] || File.join(@root, '.onceover/catalog_diff'))
        @results = Results.new(output, @refs, filters)
      end

      # @return [Integer] the exit code
      def run
        @results.clear
        compile_and_compare
        summary = @results.to_h
        counts = ["#{summary['changed'] || 0} changed"]
        counts << "#{summary['added'].size} new" if summary['added'].any?
        puts @results.notes,
             "Compared #{summary['compared']} of #{summary['expected']} catalogs, #{counts.join(', ')}",
             "Reports: #{@results.path}"
        summary['complete'] ? 0 : 1
      rescue Error => e
        @results.errors << e.message
        raise
      ensure
        @results.write_reports
      end

      private

      def compile_and_compare
        commits = @refs.transform_values { |ref| commit(ref) }
        @results.commits = commits
        # One after the other, because both fetch modules into the same r10k cache.
        commits.each { |side, sha| compile(side, sha) }

        puts @results.problems, '' if @results.problems.any?
        compare if @results.comparable?
      end

      def filters
        %i[classes nodes tags].filter_map { |name| [name.to_s, Array(@opts[name]).join(',')] if @opts[name] }.to_h
      end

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
        Dir.mktmpdir('onceover-catalog_diff-') do |tmp|
          dir = File.join(tmp, 'control-repo')
          export(sha, dir, File.join(tmp, 'index'))
          FileUtils.rm_rf(File.join(dir, 'spec'))
          FileUtils.cp_r(File.join(@root, 'spec'), dir)

          log, status = Open3.capture2e(compile_environment(side), *compile_command, chdir: dir)
          File.write(@results.log(side), log)
          check_run(side, status)
        end
      end

      def check_run(side, status)
        if (@results.compiled(side) + @results.failed(side)).empty?
          raise Error, "onceover compiled nothing from #{@refs[side]}, see #{@results.log(side)}"
        end
        return if status.success? || @results.failed(side).any?

        # Not about one catalog, for example an error in a hook.
        @results.errors << "onceover failed for #{@refs[side]}, see #{@results.log(side)}"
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

      def compile_environment(side)
        {
          'ONCEOVER_CATALOG_DIFF_DIR' => @results.path(side),
          'CI_SPEC_OPTIONS' => "#{ENV.fetch('CI_SPEC_OPTIONS', nil)} --require #{Shellwords.escape(HOOK)}",
        }
      end

      def compile_command
        command = %w[onceover run spec]
        filters.each { |name, value| command.push("--#{name}", value) }
        %i[strict_variables auto_vendored].each { |name| command.push("--#{name}") if @opts[name] }
        command
      end

      def compare
        Dir.mktmpdir do |dir|
          env = { 'RUBYLIB' => [File.join(@module, 'lib'), ENV.fetch('RUBYLIB', nil)].compact.join(File::PATH_SEPARATOR) }
          puts execute(
            env, 'puppet', 'catalog', 'diff', @results.path('old'), @results.path('new'),
            '--show_resource_diff', '--content_diff', '--output_report', @results.path('report.json'),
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
