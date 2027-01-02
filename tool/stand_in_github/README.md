# Stand-in GitHub

A local server that stands in for GitHub, for trying sync between real apps: one empty
private repository, the few REST calls the app makes, and Git over HTTP. It needs Git and
the Rust toolchain. Nothing leaves the computer. It listens on `127.0.0.1` only.

```
cd rust
cargo run --example stand_in_github -- [--port 8090] [--slow 1000]
```

It prints its address, the token and the repository (`learner/my-learning`). Give `--port`
to keep the same address across restarts; the repository itself starts empty each time.
While it runs, type `slow 1000` (KB a second, and a second's wait per request, to watch
progress or cut a transfer off), `fast`, `files` (what both branches hold) or `quit`.

## Pointing the app at it

Only **debug builds** read `LEARNING_STUDIO_TEST_SYNC_HOST`, and only a loopback address is
accepted; anything else means nothing syncs. Release and profile builds ignore it.

The app has to be started with the variable each time. Opened from its icon it talks to the
real GitHub.

- **macOS:** `flutter build macos --debug`, then
  `LEARNING_STUDIO_TEST_SYNC_HOST=http://127.0.0.1:8090 build/macos/Build/Products/Debug/learning_studio.app/Contents/MacOS/learning_studio`
- **iPad or iPhone simulator:** install a debug build, then
  `SIMCTL_CHILD_LEARNING_STUDIO_TEST_SYNC_HOST=http://127.0.0.1:8090 xcrun simctl launch <simulator> app.learningstudio.learningStudio`

Android and physical devices can't use it: the server is not on their loopback.

Two apps need two data folders, so use two of these (say the Mac and an iPad simulator, or
two simulators). A debug build on the Mac shares its data folder with an installed copy:
if that holds learning you care about, use two simulators instead.

## Connecting

There is no repository field to type in. In **Settings → Sync**, set up GitHub, then:

1. **I've made it, or have one already** (the "Create it on GitHub" button leads nowhere here).
2. Paste the token the server printed.
3. Pick `learner/my-learning` from the list.

The second app does the same, and is asked how to join if both already hold learning.
