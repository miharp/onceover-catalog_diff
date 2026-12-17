# onceover-catalog_diff

An [onceover](https://github.com/voxpupuli/onceover) plugin that shows what a change to your control repo does to the compiled catalogs.
It compiles your onceover test matrix from two branches, tags or commits and compares the results with [Catalog Diff](https://github.com/voxpupuli/puppet-catalog_diff).
You don't need an OpenVox server, OpenVoxDB or containers.

## Install

You need a control repo that already works with `onceover run spec`. Add both gems to its `Gemfile`:

```ruby
gem 'onceover-catalog_diff', git: 'https://github.com/miharp/onceover-catalog_diff'
gem 'puppet-catalog_diff', '5.0.0', git: 'https://github.com/voxpupuli/puppet-catalog_diff', tag: 'v5.0.0', require: false
```

Catalog Diff is a Puppet module, not a published gem. Bundler can still load it from Git, as long as you give the version.

## Use

```bash
bundle install
bundle exec onceover run catalog_diff --from production --to my_branch
```

`--to` defaults to `HEAD`. Only commits are compared, so commit your change first.

| Option | Purpose |
|---|---|
| `--classes`, `--nodes`, `--tags` | Compile only part of the test matrix, like `onceover run spec` |
| `--auto_vendored` | Add the modules that come with the agent package, such as `cron_core`, if your `Puppetfile` doesn't list them |
| `--strict_variables` | Compile with `strict_variables` |
| `--output DIR` | Where to save the results. The default is `.onceover/catalog_diff` |
| `--catalog_diff DIR` | Use a checkout of Catalog Diff instead of the one in the `Gemfile` |

The report is printed and saved as `report.json`, next to the catalogs and a log of each onceover run.

The command exits 1 if a catalog doesn't compile from either version, and says which one. It also exits 1 if onceover fails for another reason. Differences alone don't make it fail.

## What it compares

- Both versions are compiled with the `spec` directory of your working copy, so they get the same factsets, Hiera overrides and mocked functions.
- Edits to files served with `source => 'puppet:///modules/...'` are shown. A catalog only has the URL of such a file, so the plugin adds the content.
- Sensitive values are saved and shown only as hashes. The saved catalogs still contain everything else, so treat them like your Hiera data.

## Limits

- Each catalog has one class from `onceover.yaml`, not everything that classifies a node. Code and node blocks in `site.pp` are included only if `environment.conf` sets `manifest`. Node blocks need the node's name, see [Trusted facts](#trusted-facts).
- The report calls each combination of a class and a factset a node, so its number of nodes isn't the number of machines a change affects.
- A file whose `source` doesn't exist in the module is not reported as an error.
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
