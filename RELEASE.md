# Release Process Documentation

## Release Notes

### 4.4.0

- Phone tests scroll and swipe reliably. `swipe`, `scroll` and `scroll_to` stay away from the system gestures at the edges of the screen, keep above an open keyboard and no longer skip rows. `scroll_to` scrolls until the element is visible; before, an iOS element that was still off the screen counted as found.
- `have_value` and `have_text` read native fields as a person sees them: a field that shows only its placeholder is empty. On Android, `have_text` reads the content description of an element without text, such as an icon button.
- On native apps, `click`, `send_keys` and `clear` keep checking until `timeout` when an element looks gone for a moment. A tap is repeated only on an iPhone, and only when Appium reports that it did not happen. Typing and clearing are never repeated.
- On a real iPhone, a failed test takes no picture when another app is open. iPhone failure videos are H.264, so browsers play them.
- `APP_PATH`, `RAIDER_UDID` and `RAIDER_PLATFORM` choose the app, the device and the platform for one run. The generated GitHub workflow for phone projects uses them, starts a simulator that GitHub's Mac runners have, and stops after 60 minutes.
- Behavior change: new iPhone projects no longer close alerts by themselves, so a test can check them. To get the old behavior, add `autoDismissAlerts: true` under `appium:options` in `config/capabilities.yml`.
- The example tests of new Android projects find the example app's products.
- Scheduled runs never install gems. When gems are missing, the run is recorded as not started, and `raider schedule list` and the notification say to run `bundle install`. Run `raider schedule add` again for schedules you made before 4.4.
- New Azure Pipelines projects show their results in the Tests tab of a build.
- A failure keeps its screenshot and video whatever the test is called. Before, a slash or a very long name lost them.
- `raider new --help` shows the help instead of starting the menu.
- Existing projects get the changes to `click`, `send_keys`, `clear`, `have_value` and `have_text` with `bundle update ruby_raider`. The gestures, pictures, videos, workflows and `APP_PATH` are files in the project: copy them from a project made with `raider new` 4.4.

### 4.3.0

- `by_role` takes filters, so a test can point at one row or list item without css: `has_text:` (the text a person sees, any case), `has:` (contains `by_role(...)` or `{ css: '...' }`, can nest) and `nth:` (`0` first, `-1` last, applied after every other filter). For example `by_role('row', has_text: 'Ada')` or `by_role('listitem', has: by_role('button', name: 'Remove'))`. A list of roles matches any of them: `by_role(%w[button link], name: 'Checkout')`.
- `by_role` finds elements inside open shadow roots, and accessible names include text shown there. `click` works on a button in a shadow root whose label comes from its host element.
- Behavior change: a `by_role` locator that matched one element can now also match one in a shadow root and raise `AmbiguousMatch`. Add a `name:` or one of the new filters to pick one. `label:`, `text:` and css locators are unchanged.
- Behavior change: an unknown option in a hand-written `{ role: [...] }` locator raises `ArgumentError`. Before, it was ignored.
- Existing 4.x projects get this with `bundle update ruby_raider`. Tested in Chrome only.

### 4.2.2

- `raider generate page`, `component` and `spec` write a `require_relative` that matches where the file goes. Before, files written with `--path`, into deeper folders or with nested names (`login/form`) did not load. Default locations produce the same files as before. A new spec requires the page that exists: `<page_path>/NAME_page` first, when `config/config.yml` sets `page_path`, then `page_objects/pages/NAME`.
- Scheduled runs find gems installed with `BUNDLE_PATH` or `BUNDLE_WITHOUT` set only in your shell. `raider schedule add` now keeps both and sets them for every run; before, the schedule was added but every run failed. Projects with these settings in `.bundle/config` were never affected. If a schedule already fails this way, run `raider schedule add` for it again from the shell that has them set. On Windows this is unit-tested only.

### 4.2.1

- Works with selenium-webdriver 4.55, which removed the `Remote::BiDiBridge` class. With 4.2.0, `require 'ruby_raider/runtime'` raised `NameError: uninitialized constant Selenium::WebDriver::Remote::BiDiBridge`, so no test could start in a project that resolves selenium-webdriver 4.55 or later (Ruby 3.3+). To get the fix, run `bundle update ruby_raider`; if you pinned `selenium-webdriver` below 4.55 as a workaround, you can remove the pin.
- The generated trace and network helpers silence the deprecation warning that selenium-webdriver 4.55 logs on every `Driver#bidi` call. This applies to the whole process, so it also hides the warning for your own `driver.bidi` calls. Projects made before 4.2.1 still run, but print the warnings: add `require 'selenium-webdriver'` (if missing) and `Selenium::WebDriver.logger.ignore(:driver_bidi)` after the other `require` lines in `helpers/trace_helper.rb` and `helpers/network_helper.rb`.
- The generated GitHub workflow (`.github/workflows/test_pipeline.yml`, web projects) can be started by hand with no inputs, for example from Raider Hideout's Run tests: the `browser` input defaults to `chrome` and is no longer required.
- It takes an optional `tags` input: RSpec tags separated by commas or spaces (`smoke`, `@smoke`, `smoke, fast`, `~slow`, `type:api`; `!slow` means `~slow`), each passed to rspec as `--tag`. Blank, or a push or pull request run, runs all tests exactly as before. The value reaches the step only through an env var and each tag is checked first; anything else fails the step before rspec starts.
- Existing projects: in `.github/workflows/test_pipeline.yml`, add `required: false` and `default: chrome` to the `browser` input, add the `tags` input, and replace the Run tests step with the one from a project made with `raider new` (its `shell: bash`, the `run` script and `TAGS: ${{ inputs.tags }}` in its `env`). Mobile (`appium_pipeline.yml`) and Azure pipelines are unchanged; leave Hideout's Tag input blank for them.

### 4.2.0

- `raider schedule add NAME [SPEC_FILE ...] --every hour|day|weekday|week [--at HH:MM | :MM] [--on mon..sun] [--tag TAG] [--show-browser] [--retries 0..3] [--notify]` runs the project's tests with the computer's own scheduler (launchd, Task Scheduler, a systemd user timer or cron, as in 4.1). `raider schedule list [--json]`, `remove NAME` and `run NAME [--trigger manual|schedule]` complete it; every command takes `--project PATH`. `raider sc` is short for `raider schedule`.
- A schedule runs all tests, one tag (`--tag`), or up to 200 spec files given by path (relative, inside the project, ending `_spec.rb`); a tag and files can't be combined. Schedules live in `.raider/schedules/schedules.yml`, which `add` git-ignores; projects made with `raider new` 4.2 have the `.raider/schedules/` line from the start. The OS entry holds only the schedule's name: the selection and options are read from the yml, and checked again, at each run.
- `--show-browser` shows the browser in a scheduled run whatever the project's `headless` setting says, with no project file changed: when `RAIDER_SHOW_BROWSER=1`, the runtime drops `--headless` from the Chrome, Edge and Firefox options. Refused for projects made before 4.0 and on Linux; on macOS the user must be logged in, and Windows is unverified.
- `--retries N` re-runs each failed test up to N times inside the same run with rspec-retry (`RETRY_COUNT = N + 1`). A stop doesn't cut the tries of the test in flight short.
- `raider schedule add` refuses a project whose `Gemfile.lock` resolves an older ruby_raider, or that has no `Gemfile.lock` yet, so a schedule never fires into a bundle without `raider schedule`.
- Retried tests get a fresh browser. Before this, a retry in a generated 4.x project failed with a refused connection because the driver was already quit. The fix is in the runtime (`ruby_raider/runtime/rspec`), so it reaches every 4.x project on `bundle update ruby_raider` and also applies to manual `RETRY_COUNT=2 bundle exec rspec` runs.
- Scheduled results go to `raider-results/` (the Dashboard), one line per run in `.raider/schedules/<name>/runs.jsonl` (last 50 kept), and a copy of the last report in `.raider/schedules/<name>/last/`. `scheduler.log` is rotated once over 1 MB.
- `--notify` shows a desktop notification ("Ruby Raider: <name> failed") only when a run failed or could not start, with 4.1's channels.
- `raider schedule run` exits 0 passed, 1 failed, 2 could not start or refused, 3 another run was going: another `raider schedule run` in the project, or any run that holds `.raider/schedules/running.json` (a busy run leaves `raider-results/` alone).
- `raider schedule` runs your tests on a schedule. The 4.1 recording-without-checks commands are gone, and their schedules are removed automatically: the first `raider schedule` command in a project, or the old entry's next firing, removes them and prints one line. The folders they used are left for you to delete (see Upgrading from 4.1 in the README).

### 4.1.0 (2026-11-10)

- Flows: recordings without assertions that run on their own. `raider flow init` adds `flows/flow_helper.rb` and `flows/support/run.rb` to a Selenium web project made with 4.0 or later (and raises a `~> 4.0` Gemfile pin to `~> 4.1`); mobile and 3.x projects are refused with exit 2.
- `raider flow run NAME` runs `flows/NAME_flow.rb` headless with `bundle exec rspec`, exiting 0 completed, 1 a step failed, 2 setup failed, 3 already running. `--headed`, `--retries N` (0 to 3, whole flow, 30 s apart), `--input name=value` (read with `flow_input`) and `--trigger manual|schedule|desktop`. `--project PATH` works from any folder.
- Each run takes a per-flow lock, writes its report, screenshot, video and trace to `flow-results/<name>/<UTC time>/` (never cleaned between runs, last 20 kept) and appends one line to `.raider/flows/<name>/runs.jsonl` (last 50 kept). Flow runs never touch `raider-results/`.
- Secrets for flows go in `.raider/flows/env` (`KEY=value`), loaded only from a file you own with permissions 600 and kept out of the run log.
- `raider flow list [--json]` shows each flow and its last result. `raider f` is short for `raider flow`.
- `raider flow schedule NAME --every hour|day|weekday|week [--at HH:MM | :MM] [--on mon..sun] [--retries N] [--input name=value] [--notify]` runs a flow with the computer's own scheduler: launchd on macOS, Task Scheduler (`\RubyRaider\` folder) on Windows, a systemd user timer on Linux, or a crontab line when `systemctl --user` does not answer. No sudo or admin rights. The entry stores the absolute ruby and bundle paths (and `GEM_HOME`/`GEM_PATH` on macOS and Linux) captured when you schedule.
- `raider flow unschedule NAME` removes the OS entry, then the `.raider/flows/schedules.yml` entry. `raider flow schedules [--json]` lists each schedule with its rule, next run, last result and OS state (`ok`, `missing from <scheduler>`, `missing from schedules.yml`, `Ruby not found: re-schedule`, `unknown`).
- `--notify` (on `schedule` and on `raider flow run`) shows a desktop notification when a run fails or can not start: osascript on macOS, notify-send on Linux, a PowerShell toast on Windows.
- Only launchd has been run for real (a scheduled run fired on macOS and was unscheduled cleanly). Task Scheduler, systemd and cron are covered by unit tests only: no real Windows or Linux run before this release.

### 4.0.1

- Failure video works for web projects without `RAIDER_FFMPEG_PATH`: the RaiderHQ `ffmpeg-7.1` release is published and `RubyRaider::Ffmpeg::MANIFEST` pins the SHA-256 of its four binaries (macOS arm64 and x64, Linux x64, Windows x64). The first failing test, or `raider u video install`, downloads the one for your platform, checks it and caches it in `~/.cache/raider` (`%LOCALAPPDATA%\raider` on Windows).
- The binaries are FFmpeg 7.1.5 built from source by `.github/workflows/ffmpeg.yml` (`.github/ffmpeg/build.sh`): LGPL (no `--enable-gpl`, no `--enable-nonfree`), statically linked with libvpx 1.15.2 and zlib 1.3.1, with only the PNG input, scaling, VP8/VP9 encoding and WebM output that the video helper uses. The release carries the license texts, the source tarballs and the exact configure line. macOS binaries are ad-hoc signed, not notarized (`spctl` rejects them). Gatekeeper only checks files carrying the quarantine attribute, which a browser download gets and the gem's Net::HTTP download does not, so the gem's copy runs; a copy downloaded with a browser would be blocked.
- On other platforms (Linux arm64, for example) `RAIDER_FFMPEG_PATH` is still the way to get web videos; the `[video]` line now says so.
- Existing 4.0.0 projects need no change beyond `bundle update ruby_raider`.

### 4.0.0

- Watir is removed: `automation:watir` is no longer a valid automation value.
- Cucumber is removed: `raider new` generates RSpec projects only and `framework:cucumber` is no longer a valid framework value.
- `raider g feature`, `raider g steps` and `raider u path --feature` are removed; `raider g scaffold` always writes a spec and a page.
- Generated projects no longer emit `cucumber_step` trace groups.
- ruby_raider now depends on selenium-webdriver >= 4.30.
- Every generated project loads `require 'ruby_raider/runtime'`, which adds waiting and actionability to Selenium and Appium themselves.
- `WaitHelper`, `RaiderElement`, `helpers/wait_helper.rb` and `helpers/raider_element.rb` are removed. Page objects call Selenium and Appium directly (`driver.find_element(...)`, `element.click`, `element.send_keys`).
- New locator keys `label`, `placeholder`, `alt`, `title`, `text` and `test_id`, and `by_role(role, name:, exact:, include_hidden:, level:)`.
- `find_element` is strict: it fails with `Raider::AmbiguousMatch` when a locator matches more than one element. `find_elements` never does.
- `find_element` and `find_elements` wait for a match (`find_elements` returns `[]` at the deadline). A missing element fails with `no such element: { id: "x" } (waited 10s)`.
- `eventually` is removed. Block-form expectations retry: `expect { value }.to eq(...)` works with any value matcher. RSpec's block matchers (`raise_error`, `change`, `output`, `throw_symbol`, `yield_*`) keep their stock behaviour, and `expect(value)` without a block does not retry.
- New RSpec matchers `have_text`, `have_value`, `have_attribute`, `be_visible`, `be_hidden`, `be_enabled`, `be_disabled`, `be_checked`, `have_count`, `have_title`, `have_url`, `have_element`, `have_css` and `have_xpath`, each with `wait:`.
- `click`, `send_keys`, `clear` and `submit` wait until the element is actionable (visible, enabled, not inert, stable, receives events). `force: true` skips the checks for one call.
- Native Appium actions wait for the element to be displayed and enabled. On XCUITest an element reported as not displayed waits the full `timeout` and then raises `Raider::NotActionable`; use `force: true` or `Raider.actionability = false` as the way out.
- `config/config.yml` gets `strict` and `actionability` next to `timeout`. `raider u strict on|off` and `raider u actionability on|off` set them, and `RAIDER_TIMEOUT`, `RAIDER_STRICT`, `RAIDER_ACTIONABILITY` and `RAIDER_QUIET` apply to every project, including single-platform mobile projects, which have no `config.yml`.
- Mobile gestures (`swipe`, `scroll`, `scroll_to`) move to `helpers/gesture_helper.rb`.
- Traces record element actions from the runtime: `click`, `send_keys`, `clear` and `submit` with their locators, `within` and `waited_ms`. `text`, `find_element` and other reads are no longer steps, and there are no `eventually` groups.
- The generated Gemfile pins `raider_reporter` `~> 1.0` (1.0.0 drops the Cucumber plugin).
- Existing projects pin `gem 'ruby_raider', '~> 3.15'` (or an older `~> 3.x`) in their Gemfile, so `bundle update` never moves them to 4.0; to upgrade, change the pin to `~> 4.0` and run `bundle update ruby_raider`.

### 3.7.0

- Generated RSpec projects no longer include Allure: the `allure-rspec` and `allure-ruby-commons` gems, `helpers/allure_helper.rb`, the `allure-results` folder and `.gitignore` entry, and the Allure report and gh-pages steps in the GitHub Actions workflow are gone. `raider_reporter` is now the only reporter.
- Generated Gemfiles now require `raider_reporter` `~> 0.7`, which writes a browsable `raider-results/index.html` next to `run.json`; `bundle exec raider-reporter report` rebuilds it.
- The generated Readme's Reporting section points to the local HTML report; failure screenshots are attached to the report and to Raider.
- The unused `test_helper` and `video_stop` templates (Allure-only) are removed.

### 3.6.0

- New `ci` parameter: `raider new my_project -p framework:rspec automation:selenium ci:azure` generates an `azure-pipelines.yml` for web projects instead of the GitHub Actions workflow. `ci:github` (the default) is unchanged; any other value fails with `Invalid parameters: ci must be github or azure`.
- The pipeline runs the suite on `ubuntu-latest`, publishes `raider-results/` as a pipeline artifact and includes a `raider_comment` job that comments Raider results on pull requests via `raider-reporter comment`. It needs the `RAIDER_TOKEN` (secret) and `RAIDER_ENDPOINT` pipeline variables and the "Contribute to pull requests" permission for the build service.
- Azure Repos ignores `pr:` triggers: add the pipeline as a Build validation branch policy so pull request builds and the Raider comment run.
- The interactive menu asks "Which CI provider?" (GitHub Actions / Azure Pipelines) for web automations.
- The generated Readme gets an "Azure Pipelines" section when `ci:azure` is used.
- Mobile projects with `ci:azure` get no pipeline file yet; `raider new` prints a notice.
- Generated Gemfiles now require `raider_reporter` `~> 0.5`.

### 3.5.0

- Generated Cucumber projects now report through `raider_reporter` `~> 0.4` instead of Allure: results are written to `raider-results/` and uploaded when `RAIDER_TOKEN` and `RAIDER_ENDPOINT` are set. The reporter is activated by `require 'raider_reporter/cucumber'` in `features/support/env.rb`.
- Cucumber projects no longer include `allure-cucumber` or `helpers/allure_helper.rb`; failure screenshots are attached to Raider only, and `.gitignore` lists `raider-results` instead of `allure-results`.
- Generated Cucumber GitHub CI now passes the Raider settings to the test run, uploads `raider-results/` as an artifact and includes the `raider-comment` job, matching RSpec projects. The Allure report and gh-pages steps are removed for Cucumber. RSpec pipelines are unchanged.
- The generated Readme has a "Reporting" section for Cucumber projects too.
- Generated Gemfiles now require `raider_reporter` `~> 0.4`.

### 3.4.0

- Generated RSpec projects with GitHub CI now include a `raider-comment` job that comments Raider test results on pull requests via `raider-reporter comment`. It runs after every test job, only on pull requests, and needs the `RAIDER_TOKEN` secret and `RAIDER_ENDPOINT` variable. Cucumber projects are unchanged.
- The job needs `contents: read`, `pull-requests: write` and `statuses: write` permissions; it reports a `raider/tests` status, and pull requests from forks are skipped.
- Generated Gemfiles now require `raider_reporter` `~> 0.3`.
- Ruby Raider now requires Ruby 3.2.0 or newer.

### 3.3.0

- Generated RSpec projects now include `raider_reporter`: results are written to `raider-results/` and uploaded when `RAIDER_TOKEN` and `RAIDER_ENDPOINT` are set. Allure is still produced. Cucumber projects are unchanged.
- Screenshots (Allure too) are now taken only when an example fails, and are attached to both Allure and Raider.
- Generated GitHub CI now runs on push (main, master), pull requests and manual dispatch, passes the Raider settings to RSpec runs and uploads `raider-results/` as an artifact.
- Fixed the generated Gemfile `ruby_raider` pin so it follows the gem's own major.minor version.

---

## Overview

Ruby Raider uses a **fully automated release process**. You only need to run a single command, and everything else happens automatically via GitHub Actions.

## Prerequisites

Before releasing, ensure you have:

1. ✅ Merged all changes to `master` branch
2. ✅ All tests passing locally
3. ✅ RuboCop and Reek checks passing
4. ✅ GitHub repository configured with secrets:
   - `RUBYGEMS_API_KEY` - RubyGems API key for publishing

## One-Command Release

```bash
# For bug fixes (1.1.4 -> 1.1.5)
bin/release patch

# For new features (1.1.4 -> 1.2.0)
bin/release minor

# For breaking changes (1.1.4 -> 2.0.0)
bin/release major
```

That's it! Everything else is automated.

---

## What Happens Automatically

### 1. Local Checks (bin/release script)

The release script will:
- ✅ Verify working directory is clean
- ✅ Confirm you're on master/main branch
- ✅ Run all unit tests
- ✅ Run integration tests
- ✅ Run RuboCop linter
- ✅ Run Reek code smell detector
- ✅ Calculate new version number
- ✅ Ask for confirmation
- ✅ Update `lib/version` file
- ✅ Create git commit with version bump
- ✅ Create git tag (e.g., `v1.2.0`)
- ✅ Push commit and tag to GitHub

**If any step fails, the release is aborted.**

### 2. GitHub Actions Workflow (Triggered by Tag)

When the tag is pushed, the `.github/workflows/release.yml` workflow:

**Validation Phase:**
- ✅ Verifies version in `lib/version` matches tag
- ✅ Runs all tests again (unit + integration)
- ✅ Runs RuboCop
- ✅ Runs Reek

**Build Phase:**
- ✅ Builds the gem (`ruby_raider-X.Y.Z.gem`)

**Release Phase:**
- ✅ Generates changelog from git commits
- ✅ Creates GitHub Release with:
  - Release notes
  - Changelog
  - Gem file attachment
- ✅ Publishes gem to RubyGems.org

**All of this happens automatically within 2-3 minutes.**

---

## Example Release Flow

```bash
$ bin/release minor

🧪 Running tests...
......................................

✓ All tests and linters passed

📦 Release Summary
  Current version: 1.1.4
  New version:     1.2.0
  Bump type:       minor

This will:
  1. Update lib/version to 1.2.0
  2. Commit changes
  3. Create git tag v1.2.0
  4. Push to GitHub (triggers automated release)
  5. Publish gem to RubyGems (via GitHub Actions)
  6. Create GitHub release with changelog

Proceed with release? [y/N] y

📝 Updating version to 1.2.0...
✓ Updated lib/version

📌 Creating commit and tag...
✓ Created commit and tag v1.2.0

🚀 Pushing to GitHub...
✓ Pushed to GitHub

============================================================
🎉 Release 1.2.0 initiated successfully!
============================================================

The GitHub Actions workflow is now:
  1. Running tests
  2. Building the gem
  3. Publishing to RubyGems
  4. Creating GitHub release

Monitor progress at:
  https://github.com/RubyRaider/ruby_raider/actions

Release will be available at:
  https://github.com/RubyRaider/ruby_raider/releases/tag/v1.2.0
  https://rubygems.org/gems/ruby_raider/versions/1.2.0

✨ Thank you for contributing to Ruby Raider!
```

---

## Semantic Versioning Guide

Ruby Raider follows [Semantic Versioning](https://semver.org/):

### Patch Release (X.Y.Z+1)

**When:** Bug fixes, small improvements, no new features

**Examples:**
- Fix template rendering bug
- Update documentation
- Performance improvements
- Dependency updates

**Command:**
```bash
bin/release patch  # 1.1.4 -> 1.1.5
```

### Minor Release (X.Y+1.0)

**When:** New features, backward-compatible changes

**Examples:**
- Add new framework support
- New template system
- New CLI commands
- Enhanced functionality

**Command:**
```bash
bin/release minor  # 1.1.4 -> 1.2.0
```

### Major Release (X+1.0.0)

**When:** Breaking changes, major refactors

**Examples:**
- Drop Ruby 2.x support
- Change public API
- Remove deprecated features
- Architectural changes

**Command:**
```bash
bin/release major  # 1.1.4 -> 2.0.0
```

---

## Monitoring the Release

### 1. GitHub Actions Progress

Visit: https://github.com/RubyRaider/ruby_raider/actions

You'll see the "Automated Release" workflow running with steps:
- ✅ Checkout code
- ✅ Run tests
- ✅ Build gem
- ✅ Generate changelog
- ✅ Create GitHub Release
- ✅ Publish to RubyGems

**Expected duration:** 2-3 minutes

### 2. GitHub Release

Visit: https://github.com/RubyRaider/ruby_raider/releases

You'll see the new release with:
- Version number
- Changelog (auto-generated from commits)
- Gem file download
- Installation instructions

### 3. RubyGems.org

Visit: https://rubygems.org/gems/ruby_raider

The new version will appear within 1-2 minutes of publication.

---

## Troubleshooting

### Problem: "Working directory is not clean"

**Solution:** Commit or stash your changes first
```bash
git status
git add .
git commit -m "Your changes"
# Then try release again
```

### Problem: "Tests failed"

**Solution:** Fix the failing tests before releasing
```bash
bundle exec rspec
bundle exec rubocop --auto-correct
bundle exec reek
```

### Problem: "Version mismatch in workflow"

**Solution:** This means `lib/version` doesn't match the tag

This should never happen if using `bin/release`, but if it does:
```bash
# Check version
cat lib/version

# Update manually
echo "1.2.0" > lib/version
git add lib/version
git commit -m "Fix version"
git push
```

### Problem: "RubyGems API key not configured"

**Solution:** Add the secret in GitHub:

1. Get your RubyGems API key:
   ```bash
   curl -u your-rubygems-username https://rubygems.org/api/v1/api_key.yaml
   ```

2. Add to GitHub Secrets:
   - Go to: https://github.com/RubyRaider/ruby_raider/settings/secrets/actions
   - Click "New repository secret"
   - Name: `RUBYGEMS_API_KEY`
   - Value: (paste your API key)
   - Click "Add secret"

### Problem: "Failed to push to GitHub"

**Solution:** Check your authentication
```bash
# Test push access
git push origin master

# If using HTTPS, you may need a personal access token
# If using SSH, ensure your key is added
```

---

## Manual Release (Backup Method)

If the automated system fails, you can release manually:

```bash
# 1. Update version
echo "1.2.0" > lib/version

# 2. Commit
git add lib/version
git commit -m "Bump version to 1.2.0"

# 3. Create tag
git tag -a v1.2.0 -m "Release version 1.2.0"

# 4. Push
git push origin master
git push origin v1.2.0

# 5. Build gem
gem build ruby_raider.gemspec

# 6. Push to RubyGems
gem push ruby_raider-1.2.0.gem

# 7. Create GitHub Release manually
# Visit: https://github.com/RubyRaider/ruby_raider/releases/new
```

---

## Release Checklist

Before releasing, verify:

- [ ] All PRs merged to master
- [ ] CHANGELOG or commit messages are clear
- [ ] Tests passing locally (`bundle exec rspec`)
- [ ] RuboCop passing (`bundle exec rubocop`)
- [ ] Reek passing (`bundle exec reek`)
- [ ] Version bump type is correct (patch/minor/major)
- [ ] GitHub Actions secrets configured (RUBYGEMS_API_KEY)

Then run:

```bash
bin/release [patch|minor|major]
```

And monitor at:
- https://github.com/RubyRaider/ruby_raider/actions

---

## Post-Release

After a successful release:

1. ✅ Verify gem on RubyGems: https://rubygems.org/gems/ruby_raider
2. ✅ Check GitHub Release: https://github.com/RubyRaider/ruby_raider/releases
3. ✅ Test installation:
   ```bash
   gem install ruby_raider -v 1.2.0
   raider --version
   ```
4. ✅ Announce release (Twitter, Discord, etc.)
5. ✅ Update website if needed

---

## Configuration Files

### Release Workflow
- **File:** `.github/workflows/release.yml`
- **Trigger:** Push of tag matching `v*.*.*`
- **Actions:** Test → Build → Release → Publish

### Release Script
- **File:** `bin/release`
- **Usage:** `bin/release [major|minor|patch]`
- **Purpose:** Local validation and version bumping

### Version File
- **File:** `lib/version`
- **Format:** Single line with version number (no 'v' prefix)
- **Example:** `1.2.0`

---

## FAQ

**Q: Can I release from a branch?**
A: The script will warn you. It's recommended to release from master/main only.

**Q: Can I skip tests?**
A: No. Tests are mandatory for releases to ensure quality.

**Q: How do I rollback a release?**
A: You can't unpublish from RubyGems, but you can:
1. Yank the version: `gem yank ruby_raider -v X.Y.Z`
2. Release a new patch version with fixes

**Q: What if the GitHub Actions workflow fails?**
A: Check the logs, fix the issue, delete the tag, and try again:
```bash
git tag -d v1.2.0
git push origin :refs/tags/v1.2.0
# Fix issue, then re-run bin/release
```

**Q: How long does a release take?**
A: ~2-3 minutes from pushing the tag to gem being available on RubyGems.

---

## Support

If you encounter issues with the release process:

1. Check the [troubleshooting section](#troubleshooting)
2. Review GitHub Actions logs
3. Open an issue: https://github.com/RubyRaider/ruby_raider/issues

---

**Last Updated:** 2026-02-10
**Automation Version:** 1.0
