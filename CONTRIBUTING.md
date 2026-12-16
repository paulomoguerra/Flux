# Contributing to Flux

## Run the tests

Use Xcode 27 on an Apple Silicon Mac with the Metal toolchain installed. Generate the Xcode project from the checked-in configuration.

```sh
zsh Scripts/generate.sh
xcodebuild test -project Flux.xcodeproj -scheme Flux \
  -destination 'platform=macOS,arch=arm64' -configuration Debug \
  -derivedDataPath DerivedData -onlyUsePackageVersionsFromResolvedFile
python3 -B Scripts/dev/gym/test_voice_latency.py
```

Tests that read a physical microphone format run only if the test host already has permission. Live recording is opt-in with `TEST_RUNNER_FLUX_REAL_MIC=1`. The other audio unit tests use synthetic buffers.

## Reproduce a desktop issue safely

Build the Debug app and the practice window. Use Cua Driver on an unlocked Mac. Run these checks one at a time with no other instance of FluxGym open.

```sh
zsh Scripts/build.sh Debug
zsh Scripts/dev/gym/build.sh
python3 -B Scripts/dev/gym/chat.py
python3 -B Scripts/dev/gym/browser.py
python3 -B Scripts/dev/gym/voice_latency.py --check
python3 -B Scripts/dev/gym/voice_latency.py --rounds 3
```

The chat tests use a private practice window. The browser test needs Brave and opens disposable local pages. The latency harness uses synthetic Portuguese voice files and a test profile. It measures the first effect in the practice window. A spoken success message alone cannot pass the test.

The following checks also use signed-in provider accounts with synthetic prompts. They can count toward your subscription allowance.

```sh
python3 -B Scripts/dev/gym/context.py
python3 -B Scripts/dev/gym/chat.py codex claude
python3 -B Scripts/dev/gym/browser.py --articles codex claude
```

## Shared usage data

The optional usage data goes to the address in `Flux/Support/Telemetry.swift`. If you publish your own version of Flux, change it to a receiver of yours or remove the switch. The receiver is in [server](server). Run its tests with `npm install && npm test` in that folder. A Debug build sends to `FLUX_TELEMETRY_URL` when that variable is set.

Any new field must be a code from a fixed list. Never add text, names, paths, dates or an identifier that lasts beyond one launch.

## Propose a change

Describe the command, the expected effect, the actual effect, and your macOS and app versions. Use fictional names and synthetic inputs. Keep real messages, screenshots with personal information, voice samples, keys, logs, local workspace paths and signing identities out of issues and commits.

For interface changes, check Portuguese and English at the minimum window size. For actions, add a regression test that observes the effect and a negative case that verifies the wrong control stays untouched. Never test a send against a real recipient.

Edit `project.yml` for project settings. If dependencies change, update and review `Config/Package.resolved` with the change. The generated Xcode project and DerivedData are local.
