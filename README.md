# Learning Studio

Learning Studio is a reading and practice app for long technical courses. A
teacher leads each lesson: you read, predict, answer checks and review what you
missed. The teacher works from the course itself, so the app is complete without
any language model. You can connect one if you want typed replies from it.

The app is written in Flutter over a Rust core. The first course is
[LLM Research Engineer 2027](https://github.com/learning-studio-app/course-llm-research-engineer).

## Screenshots

| Today | Before the prediction | After it |
|---|---|---|
| <img src="docs/screenshots/phone_today.png" alt="Today on a phone" width="200"> | <img src="docs/screenshots/phone_prediction_before.png" alt="A prediction to make" width="200"> | <img src="docs/screenshots/phone_prediction_after.png" alt="The key idea beside the prediction" width="200"> |
| **That lost me** | **A model's answer** | **Recap** |
| <img src="docs/screenshots/phone_lost_me_dark.png" alt="Which idea feels shaky, dark theme" width="200"> | <img src="docs/screenshots/phone_model_answer.png" alt="A reply from a local model" width="200"> | <img src="docs/screenshots/phone_recap.png" alt="The recap page" width="200"> |

| Laptop | |
|---|---|
| <img src="docs/screenshots/laptop_today.png" alt="Today on a laptop" width="420"> | <img src="docs/screenshots/laptop_prediction_after.png" alt="A prediction compared" width="420"> |
| <img src="docs/screenshots/laptop_lost_me.png" alt="That lost me on a laptop" width="420"> | <img src="docs/screenshots/laptop_model_answer_dark.png" alt="A model answer, dark theme" width="420"> |
| <img src="docs/screenshots/laptop_provider_setup.png" alt="Setting up a model" width="420"> | <img src="docs/screenshots/laptop_recap.png" alt="The recap page on a laptop" width="420"> |

These are rendered by the test harness from the real course, with a stand-in
core and model:
`LS_DOCS_SHOTS=1 flutter test tool/shots_test.dart`.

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

"From the course only" is the default. To set up a model, open **Settings**,
then **Teacher model**, and choose a kind.

1. For a cloud provider, paste your key in **Key** and press **Save key**. The
   address is filled in; it is under **Advanced** if you need to change it. For a
   local server, pick a **Preset** (Ollama, MLX or Custom) and check the
   **Address**. A key is optional there.
2. Press **Load models** and then **Choose from …**, or type the id in **Model**.
3. Press **Test**. When it says it works, press **Use this model**.

**Stop using** goes back to the course only.

| Kind | Address (filled in for you) | Key |
|---|---|---|
| Claude | `https://api.anthropic.com` | From [platform.claude.com](https://platform.claude.com) |
| OpenAI | `https://api.openai.com/v1` | From [platform.openai.com](https://platform.openai.com/api-keys) |
| Gemini | `https://generativelanguage.googleapis.com/v1beta/openai` | From [Google AI Studio](https://aistudio.google.com/apikey) |
| OpenRouter | `https://openrouter.ai/api/v1` | From [openrouter.ai/keys](https://openrouter.ai/keys) |
| Local server, Ollama preset | `http://localhost:11434/v1` | Optional |
| Local server, MLX preset | `http://localhost:8080/v1` | Optional |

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
2. In the app, enter the computer's address in **Address**, for example
   `http://192.168.1.20:11434/v1`.
3. Keep both devices on the same network. Allow the local network prompt if the
   system shows one. If the first test fails while the prompt is open, test again.

Anyone on that network can then reach the server, so do this only on a network
you trust. Plain `http` is accepted only for this device, private network
addresses and names ending in `.local`. Everything else needs `https`. If a
`.local` name does not resolve, use the IP address.

## Privacy

- Your progress, answers, questions, conversations and notes stay on this
  device and in your own device backups, unless you turn on a teacher model or
  sync, described below. There is no account, no telemetry and no crash upload.
- The app itself makes these network requests: course files from GitHub, papers
  you open from the address you give (arXiv, for example), requests to the
  teacher model you set up and turned on, and sync with your own GitHub
  repository if you set it up.
- With a model, what you write in a lesson is sent to it together with the page
  you are on, this page's recent conversation and, unless you pause it, what the
  app has worked out about the step's topics from your answers.
- When you ask about a paper, the passage you select, or the text of the page you
  are on, is sent with your question, the paper's title and abstract, this
  paper's recent conversation and, unless you pause it, what the app has worked
  out about the ideas the paper leans on. The PDF file itself is not.
- Your topic pages, your About you page and your notes on the lesson's topics, or
  the paper's without the About you page,
  are sent to a model on this device. They go to a model on your network or the
  internet only after you agree, and the app asks again for each provider and
  server. Settings shows the full list under "What is sent?".
- Never sent to a model: the wording, choices, answers and explanations of
  checks you have not tried, other pages' conversations, and learner
  identifiers. If your message holds the words of such a check, the app answers
  from the course and sends nothing. It can miss one you have reworded.
- Sync is off until you set it up. It then keeps your progress, answers, topic
  pages, notes, highlights and list of papers in a GitHub repository you choose,
  and your conversations if you include them. With **Keep PDFs and pictures in
  step** on, your PDFs and pictures of up to 50 MB each go there too, on a branch
  of their own; before the first upload the app asks, and you can keep them on
  the device or send them on Wi-Fi only. The app checks before every sync that
  the repository is private and stops if it is not. Keys, sign-ins, model
  settings and downloaded courses are never synced. What is in the repository
  stays there until you delete the repository on GitHub: its history keeps PDFs,
  pictures and text you have since deleted.
- API keys are kept in the system's secure store (Keychain, Android Keystore,
  Windows credential protection, or the Linux secret service). They are not
  written to app files, logs or exports. Each key is kept with the server
  address you saved it for and is only ever sent there.
- System backups are separate from the app. On Android nothing of the app's goes
  into cloud backup; moving to a new device by direct transfer copies your
  learning data but not the key store (Android 9 or later; older versions
  transfer nothing). On iOS and macOS your learning data can be part of a
  backup, and Apple's encrypted device backups can include keychain items.
- If you use voice, your device's speech service turns your speech into text.
  On iOS, macOS and Android its maker may process the audio; on Windows
  recognition stays on the device. The app keeps no recordings.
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

After a deliberate change to how the teacher's cards look, retake their golden
images with `flutter test --update-goldens test/cards_test.dart` and look at
them before committing. The cards are rendered with
[a2ui_flutter](https://pub.dev/packages/a2ui_flutter) from the app's own catalog
in `lib/cards`.

[tool/mock_provider](tool/mock_provider) is a small local server for trying the
model connection without a real provider. Icons are generated from
`assets/icon/icon.svg` with `python3 tool/make_icons.py`.

`cargo test` also runs the plugin's paper store over records the app wrote
(it needs Node, and is skipped without it except on CI). The store is a copy in
`rust/tests/fixtures/plugin_paper_store`; refresh it after the plugin's
`paper_reader.mjs` changes with
`node tool/refresh_plugin_paper_store.mjs ../learning-studio`. The test PDFs come
from `python3 tool/make_test_pdfs.py`.

The specification is in [docs](docs).

## Third-party software

The paper reader draws PDFs with [pdfrx](https://pub.dev/packages/pdfrx) (MIT)
over [PDFium](https://pdfium.googlesource.com/pdfium/) (BSD-3-Clause and
Apache-2.0), which the build downloads from
[pdfium-binaries](https://github.com/bblanchon/pdfium-binaries). The licences of
PDFium and the libraries inside it are in `assets/licenses/pdfium` and on the
app's licence page; `tool/vendor_pdfium_licences.py` updates them when the PDFium
release changes.

## Licence

See [LICENSE](LICENSE).
