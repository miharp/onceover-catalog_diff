# onceover-catalog_diff

[![License](https://img.shields.io/github/license/miharp/onceover-catalog_diff.svg)](https://github.com/miharp/onceover-catalog_diff/blob/main/LICENSE)
[![Test](https://github.com/miharp/onceover-catalog_diff/actions/workflows/test.yml/badge.svg)](https://github.com/miharp/onceover-catalog_diff/actions/workflows/test.yml)
[![Release](https://github.com/miharp/onceover-catalog_diff/actions/workflows/release.yml/badge.svg)](https://github.com/miharp/onceover-catalog_diff/actions/workflows/release.yml)
[![RubyGem Version](https://img.shields.io/gem/v/onceover-catalog_diff.svg)](https://rubygems.org/gems/onceover-catalog_diff)

See which resources a change to your control repo adds, removes or changes in each role, before you merge it.

onceover-catalog_diff is an [onceover](https://github.com/voxpupuli/onceover) plugin. It compiles your onceover test matrix from two branches, tags or commits and compares the catalogs with [Catalog Diff](https://github.com/voxpupuli/puppet-catalog_diff).

On GitHub, a pull request that raises one value in the Hiera data and adds a file to a profile gets this report. It shows the new file, the changed class parameter, and the effect on the content of `nginx.conf`, whose template the pull request doesn't touch:

![A job summary with a table of the changed catalogs and the diff of one role](docs/github-summary.png)

The [demo control repo](https://github.com/miharp/openvox-catalog-diff-demo) runs it on pull requests with the workflow in `.github/workflows/onceover.yml`.

## Why use it

- **You review what a change does, not only how it reads.** One line of Hiera data, an edit to a profile or another module version in the `Puppetfile` can change resources in many roles. The report names each role that changes and shows every resource, parameter and line of file content that differs.
- **It needs no infrastructure.** There is no OpenVox server, OpenVoxDB or container to run, and no access to production to arrange, because the facts come from the factsets in your repo. It runs wherever `onceover run spec` runs, such as a laptop or a hosted CI runner.
- **It uses the tests you have.** The classes, factsets and mocks of your onceover tests decide what is compiled. If `onceover run spec` passes, you add two gems and run one command.
- **It finds problems that a compile test passes.** A catalog compiles even if a file's `source` isn't in any module, but the agent fails on that file. The plugin reports it. It also shows edits to files served with `source`, although a catalog only has their URL.
- **Reviewers get the result where they already look.** GitHub shows a Markdown summary on the workflow run. GitLab lists one test per catalog in its test report. Scripts read a JSON summary.
- **You can prove that a refactoring changes nothing.** With `--fail_on_changes`, the command fails if a catalog changed or is new.

## Get started

You need a control repo that already works with `onceover run spec`. Add both gems to its `Gemfile`:

```ruby
gem 'onceover-catalog_diff', '~> 0.2'
gem 'puppet-catalog_diff', '5.0.0', git: 'https://github.com/voxpupuli/puppet-catalog_diff', tag: 'v5.0.0', require: false
```

The plugin comes from [rubygems.org](https://rubygems.org/gems/onceover-catalog_diff). Catalog Diff is a Puppet module, not a published gem. Bundler can still load it from Git, as long as you give the version.

Then compare two versions:

```bash
bundle install
bundle exec onceover run catalog_diff --from production --to my_branch
```

`--to` defaults to `HEAD`. Only commits are compared, so commit your change first.

The report is printed. This is part of the output for a branch that pins an older agent version and adds a file. The omitted lines are marked with `...`:

```diff
$ bundle exec onceover run catalog_diff --from production --to change
...
role::agent on agent01.example.com                           3.0408163265306123%
...
Only in new:
        file[/etc/catalog-diff-test]
...
Differences as diff:
        Package[openvox-agent]
        package{"openvox-agent":
-            ensure => "8.34.0-1.el9"
+            ensure => "8.33.0-1.el9"
        }
...
8 out of 11 nodes changed.                                    2.513531559547319%
...
Compared 11 of 11 catalogs, 8 changed
```

## Use it in CI

The reports are written even if the command stops early, so publish them if it fails, too.

> **Caution:** the reports show changed values, including the content of files. Anyone who can see the CI job can read them.

### GitHub Actions

This job shows `summary.md` on the page of the workflow run, as in the picture at the top:

```yaml
on: pull_request

jobs:
  catalog_diff:
    runs-on: ubuntu-latest
    steps:
      - uses: actions/checkout@v7
        with:
          fetch-depth: 0 # the target branch is needed, too
      - uses: ruby/setup-ruby@v1
        with:
          ruby-version: '3.4'
          bundler-cache: true
      - run: bundle exec onceover run catalog_diff --from "origin/$GITHUB_BASE_REF"
      - if: ${{ !cancelled() }}
        run: cat .onceover/catalog_diff/summary.md >> "$GITHUB_STEP_SUMMARY"
```

For a pull request, GitHub checks out a merge commit that it made itself, so the summary also names the commit of the pull request that it merges. The diffs are shown without a click if they are short.

### GitLab CI

This job adds `junit.xml` to the merge request and keeps all reports:

```yaml
catalog_diff:
  image: ruby:3.4
  rules:
    - if: $CI_PIPELINE_SOURCE == "merge_request_event"
  variables:
    GIT_DEPTH: 0
  before_script:
    - bundle install
  script:
    - bundle exec onceover run catalog_diff --from "$CI_MERGE_REQUEST_DIFF_BASE_SHA"
  artifacts:
    when: always
    paths:
      - .onceover/catalog_diff/
    reports:
      junit: .onceover/catalog_diff/junit.xml
```

A test fails if its catalog doesn't compile or has a file whose source is missing. A catalog that only changed passes, and the number of changes is in the name of its test, such as `role::web on web01 (2 changes)`. The test of a new class passes as `role::mail on web01 (new)`. With `--fail_on_changes`, the tests of changed and new catalogs fail instead, so the merge request lists them.

The merge request lists only failed tests. To see the changes, open **Full report**, filter the tests by `change`, and select **View details**.

## What a run reports

Besides the differences, a run reports these cases:

- **A catalog that doesn't compile.** The report says from which version, so you can tell a change that breaks a role from a role that was already broken.
- **A new class.** A class that your change adds can't compile from the old version. Its catalogs are reported as new.
- **A missing file source.** A file in the new version has a `source` that isn't in any module. Such a catalog compiles and is compared, but the agent would fail on that file:

  ```text
  role::web on web01 has a file source that is missing from my_branch:
    File[/etc/app.conf]: puppet:///modules/profile/app.conf
  ```

The command exits with one of these codes:

| Exit code | Meaning |
|---|---|
| 0 | Every catalog compiled and was compared, or is new. Differences alone don't make the command fail |
| 1 | A catalog doesn't compile from one of the versions, a file source is missing from the new version, or onceover failed for another reason |
| 2 | Only with `--fail_on_changes`: a catalog changed or is new, and nothing in the row above applies |

Use `--fail_on_changes` for a change that should leave every catalog as it is, such as a refactoring. A difference that an exclude or ignore option leaves out doesn't count.

## Options

| Option | Purpose |
|---|---|
| `--from REF` | The branch, tag or commit to compare from. Required |
| `--to REF` | The branch, tag or commit to compare to. The default is `HEAD` |
| `--classes`, `--nodes`, `--tags` | Compile only part of the test matrix, like `onceover run spec` |
| `--auto_vendored` | Add the modules that come with the agent package, such as `cron_core`, if your `Puppetfile` doesn't list them |
| `--strict_variables` | Compile with `strict_variables` |
| `--fail_on_changes` | Exit 2 if a catalog changed or is new |
| `--exclude_classes` | Leave classes out of the comparison |
| `--exclude_defined_resources` | Leave out resources of types with `::` in the name, such as `Nginx::Resource::Server` |
| `--exclude_resource_types TYPES` | Leave out resources of these types, separated by commas |
| `--ignore_parameters NAMES` | Leave these parameters out of every resource, separated by commas |
| `--output DIR` | Where to save the results. The default is `.onceover/catalog_diff` |
| `--catalog_diff DIR` | Use a checkout of Catalog Diff instead of the one in the `Gemfile` |

The four options that leave something out are those of Catalog Diff. Use them for differences that you expect in every run and don't want to review:

```bash
bundle exec onceover run catalog_diff --from production --exclude_resource_types notify,concat::fragment --ignore_parameters alias
```

The report says what was left out, so a reviewer can see that it doesn't show every change.

## Output files

The output directory has:

- `summary.md`: the changes to each catalog, for reviewers
- `junit.xml`: one test per catalog, for CI systems that show test results
- `summary.json`: whether the run was complete, for scripts
- `report.json`: Catalog Diff's report of every difference
- `old/` and `new/`: the catalogs
- `old.log` and `new.log`: the output of each onceover run

### Check the result in a script

`summary.json` says what a run covered:

```json
{
  "complete": false,
  "old": { "ref": "production", "commit": "9a53c87..." },
  "new": { "ref": "my_branch", "commit": "d47b07c..." },
  "filters": {},
  "diff_options": {},
  "expected": 11,
  "compared": 10,
  "changed": 8,
  "added": [],
  "failures": [
    { "catalog": "role::web on web01", "side": "new", "message": "Evaluation Error: ..." }
  ],
  "errors": []
}
```

- `complete` is true if every expected catalog compiled without problems and was compared, or is new, and no file source is missing. Without `--fail_on_changes`, it matches exit code 0.
- `expected` counts the combinations of a class and a factset that onceover was going to compile. With `--classes`, `--nodes` or `--tags`, see `filters`, that is only part of your test matrix.
- `diff_options` has the options of the run that leave something out of the comparison. It is empty if the report shows every change.
- `changed` is null if nothing was compared.
- `failures` also lists a catalog of the new version that has a file whose source is missing. Its `message` names the file and its sources.
- `added` lists the catalogs of classes that only the new version has. They count as expected, but not as compared or as failures.
- `errors` lists problems that aren't about one catalog, such as a branch that doesn't exist.

## What it compares

- Both versions are compiled with the `spec` directory of your working copy, so they get the same factsets, Hiera overrides and mocked functions.
- Edits to files served with `source => 'puppet:///modules/...'` are shown. A catalog only has the URL of such a file, so the plugin adds the content.
- A file's sources are checked only if all of them are `puppet:///modules/...` URLs. Other sources are not, such as an HTTP URL, a path on the node, or a URL that names a server, as in `puppet://files.example.com/modules/...`.
- Sensitive values are saved and shown only as hashes. The saved catalogs still contain everything else, so treat them like your Hiera data.

> **Caution:** Deferred functions really run, on the machine that compiles the catalogs. One that reads a secret from Vault, for example, needs access from there. Its result is saved and shown in plain text unless the function returns a Sensitive value.

## Limits

- Each catalog has one class from `onceover.yaml`, not everything that classifies a node. Code and node blocks in `site.pp` are included only if `environment.conf` sets `manifest`. Node blocks need the node's name, see [Trusted facts](#trusted-facts).
- An external node classifier (ENC) isn't called. `onceover.yaml` takes its place for the classes. The class parameters and top-scope variables that yours sets are missing from the catalogs unless your onceover tests set them, too: parameters in Hiera data that only `spec/hiera.yaml` reads, variables in a file in `spec/pre_conditions`.
- The report calls each combination of a class and a factset a node, so its number of nodes isn't the number of machines a change affects.
- Functions that query OpenVoxDB need a mock in `onceover.yaml`.
- The onceover options for other file locations, such as `--puppetfile` or `--spec_dir`, are refused.
- Git submodules are left empty.

## Trusted facts

To test code that reads `$trusted`, add a `trusted` key at the top level of the factset, next to `values`. Put the extensions directly in it:

```json
{
  "name": "web01",
  "values": {},
  "trusted": {
    "certname": "web01.example.com",
    "pp_role": "web"
  }
}
```

`$trusted['extensions']['pp_role']` is then `web`. Without `certname`, onceover uses the name of the machine it runs on.

## Develop

```bash
bundle install
bundle exec rake spec rubocop
```

Set `OPENVOX_GEM_VERSION=9.0` before `bundle install` to test with OpenVox 9.

### Release

1. Set the version in `onceover-catalog_diff.gemspec` in a pull request and merge it.
2. Create a signed tag `vX.Y.Z` on the merge commit and push it. The `Release` workflow publishes the gem to rubygems.org. It uses a trusted publisher, so there is no API key, and it stops if the tag isn't the version in the gemspec.
3. Write the release notes on GitHub.

To publish a tag that exists already, start the `Release` workflow by hand and give it the tag.
