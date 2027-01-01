# Learning Studio

Learning Studio is a reading and practice app for long technical courses. A
teacher leads each lesson: you read, predict, answer checks and review what you
missed. The teacher works from the course itself, so the app is complete without
any language model. You can connect one if you want typed replies from it.

The app is written in Flutter over a Rust core. The first course is
[LLM Research Engineer 2027](https://github.com/learning-studio-app/course-llm-research-engineer).

## Screenshots

Screenshots will be placed in [docs/screenshots](docs/screenshots).

## Run it

You need [Flutter](https://docs.flutter.dev/get-started/install) 3.50.4 and Rust
installed with [rustup](https://rustup.rs). The Rust core is built as part of
the Flutter build.

```sh
flutter pub get
flutter run --release
```

`flutter devices` lists the targets. Add `-d <id>` to choose one.

| Platform | What else you need | Command |
|---|---|---|
| Linux | `clang cmake ninja-build pkg-config libgtk-3-dev liblzma-dev libsecret-1-dev libmpv-dev` | `flutter run -d linux` |
| macOS 12 or later | Xcode and CocoaPods | `flutter run -d macos` |
| Windows | Visual Studio with "Desktop development with C++" and the C++ ATL component | `flutter run -d windows` |
| Android 7 or later | Android Studio or the Android SDK, JDK 17 or later | `flutter run -d <device>` |
| iOS 15 or later | A Mac with Xcode and CocoaPods. A real iPhone or iPad also needs your signing team in Xcode | `flutter run -d <device or simulator>` |

On Linux, saving an API key needs a running secret service such as GNOME Keyring
or KWallet. The app runs without one, but cannot keep a key.

## Connect a model

Open **Settings**, then **Teacher model**. Choose a kind, enter what it asks
for, load the model list, press **Test**, then use the model. "From the course
only" is the default.

| Kind | Address (filled in for you) | Key |
|---|---|---|
| Claude | `https://api.anthropic.com` | From [platform.claude.com](https://platform.claude.com) |
| OpenAI | `https://api.openai.com/v1` | From [platform.openai.com](https://platform.openai.com/api-keys) |
| Gemini | `https://generativelanguage.googleapis.com/v1beta/openai` | From [Google AI Studio](https://aistudio.google.com/apikey) |
| OpenRouter | `https://openrouter.ai/api/v1` | From [openrouter.ai/keys](https://openrouter.ai/keys) |
| Local server, Ollama preset | `http://localhost:11434/v1` | Not needed |
| Local server, MLX preset | `http://localhost:8080/v1` | Not needed |

The cloud providers charge your account for what you use.

### Ollama

Install [Ollama](https://ollama.com), download a model and leave Ollama running.

```sh
ollama pull llama3.2:3b
```

Choose **Local server** and the **Ollama** preset.

### MLX (Apple silicon)

```sh
pip install mlx-lm
mlx_lm.server --model mlx-community/Llama-3.2-3B-Instruct-4bit --port 8080
```

Choose **Local server** and the **MLX** preset.

### From a phone or tablet

`localhost` means the phone itself. To use a server on your computer:

1. Let the server accept connections from your network. For Ollama, start it
   with `OLLAMA_HOST=0.0.0.0 ollama serve`. For MLX, add `--host 0.0.0.0`.
2. In the app, enter the computer's address, for example
   `http://192.168.1.20:11434/v1`.
3. Keep both devices on the same network. Allow the local network prompt if the
   system shows one. If the first test fails while the prompt is open, test again.

Anyone on that network can then reach the server, so do this only on a network
you trust. Plain `http` is accepted only for this device, private network
addresses and names ending in `.local`. Everything else needs `https`. If a
`.local` name does not resolve, use the IP address.

## Privacy

- Your progress, answers, questions, conversations and notes are stored on this
  device. There is no account, no telemetry and no crash upload.
- The app itself makes only two kinds of network request: course files from
  GitHub, and requests to the teacher model you set up and turned on.
- With a model, what you write in a lesson is sent to it together with the page
  you are on. Notes, other lessons' conversations, answer keys of unanswered
  checks and learner identifiers are not sent.
- API keys are kept in the system's secure store (Keychain, Android Keystore,
  Windows credential protection, or the Linux secret service). They are not
  written to app files, logs or exports.
- System backups are separate from the app. Android backups leave the key store
  out. Your learning data can be part of an Android, iOS or macOS backup, and
  Apple's encrypted device backups can include keychain items.
- Links to videos and sources open outside the app.

## Develop

Tests read the course from a checkout beside this repository,
`../course-llm-research-engineer`, at the commit in `assets/course_pins.json`.
Set `LS_COURSE_DIR` to use another folder.

```sh
git clone https://github.com/learning-studio-app/course-llm-research-engineer.git ../course-llm-research-engineer
(cd rust && cargo fmt --check && cargo clippy --all-targets -- -D warnings && cargo test)
flutter analyze
dart format --output=none --set-exit-if-changed lib test tool
flutter test
```

[tool/mock_provider](tool/mock_provider) is a small local server for trying the
model connection without a real provider. Icons are generated from
`assets/icon/icon.svg` with `python3 tool/make_icons.py`.

The specification is in [docs](docs).

## Licence

See [LICENSE](LICENSE).
