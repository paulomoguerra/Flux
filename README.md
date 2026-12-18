# Flux

[Português do Brasil](README.pt-BR.md) · [Contributing](CONTRIBUTING.md) · [MIT license](LICENSE)

Flux is a voice assistant for Apple Silicon Macs. Hold a shortcut to speak in Portuguese or English, or type into the console. A small movable panel shows what Flux heard and what it is doing. The reply appears next to the pointer, goes along with it until it rests, and leaves once there was time to read it.

<p align="center"><img src="docs/screens/conversation.png" width="850" alt="Flux Studio with a voice control panel and a short conversation in Portuguese"></p>

## Try a conversation

1. Open a chat in T3 Code and say **“Escreve assim.”** Wait for **“Pode ditar.”**
2. Say **“Ativa as automações.”** Check the draft in the editor.
3. Say **“Envia.”** Flux checks the same window, thread, field and text before pressing the submit arrow. It distinguishes submitting a message, queuing it and steering a task. The draft expires after three minutes.

In one breath: **“Coloca na fila: revisa os testes”** or **“Manda ele revisar os testes.”** Flux delivers those through T3 Code’s own command (`t3 thread send`) to the conversation on screen, so it does not matter what the button looks like. An idle agent starts, and a busy one gets the message next. “Envia” and “Coloca na fila” also send what you typed there yourself.

Try this first in a disposable chat. A successful submission can start work in the receiving app.

<p align="center"><img src="docs/screens/rest.png" width="175" alt="Idle Flux panel with Listen, expand and close controls"> &nbsp; <img src="docs/screens/feedback.png" width="374" alt="Expanded panel showing the recognized question and its answer"></p>

## What you can do

| Say | What Flux checks |
| --- | --- |
| “Rola pra baixo.” / “Vai pro fim.” | What is on the window really moved, also with the pointer on a video, a link or a tab, and in PDFs. A step is most of one screen. |
| “O que você acha desse título?” | It is an opinion to give, not an order. Flux looks at the window, takes a side and touches nothing. |
| “Boa.” / “Semana que vem eu envio isso.” | It is talk. Nothing is done and nothing is answered. |
| “Troca Cidade por Natal.” / “Limpa o campo Busca.” | Only that field changed, and it holds what was asked. |
| “Rola a conversa pra baixo.” | The WhatsApp message pane moved, independently of the sidebar. |
| “Mais um pouco.” | The preceding scroll was verified in this window within 15 seconds. |
| “Não é com Z, é com S.” / “Apaga essa palavra e escreve Muse.” / “Deixa mais educado.” | The text in the field is still the one Flux read, in the same conversation. Codex or Claude changes only what you meant, and nothing is sent until you say so. |
| “Não, troca 10 por 11.” | The original draft still matches and the edit has a single interpretation. |
| “Sobre o que é essa matéria?” then “E a Siri?” | The same document is open. Flux reads it again for the follow-up. |
| “Me avisa quando terminar.” / “Quando terminar, clica em Publicar.” | The window in front stopped changing. Flux reads its text only on the Mac, for up to 2 hours, and cannot tell success from failure. |
| “E coloca a data também.” / “Mas não envia ainda.” | Said while a model works, it joins that job. Nothing is sent while an addition is unread, and a message changed this way stays as a draft. |
| “Desfaz tudo.” | Each thing the last task changed is still as Flux left it. It then says what stayed and what has no way back. |
| “Marca dentista quinta às 15h.” / “O que eu tenho amanhã?” | The calendar confirmed the event. Also reminders, notes, an e-mail draft that is never sent, and the text of a public page. With Codex or Claude. |
| “Revisa o pull request e faz o deploy da landing page.” | English words inside Portuguese. Cohere Transcribe 2.0, the default recognizer, gets them right on its own. With the recognizer in macOS and the voice set to Portuguese and English, Whisper hears the sentence again on the Mac and Codex or Claude gets both readings. |
| “Faz a mesma coisa com a planilha.” / “Não, era o contrato.” / “O que você acabou de clicar?” | The last ten turns go along with the request: what was said, what Flux did and what stopped it. With the journal on, also after Flux was closed and opened again. With Codex or Claude. |
| “Abre duas threads na Padaria, uma no Claude Code pra corrigir o login e outra no Pi pra escrever o readme.” | Each coding thread runs apart from Flux in T3 Code, with the agent and model you name, on the project you name. Two on the same project get a copy and a branch each. Flux says when one ends, fails or waits for you. |
| “Fecha essa janela.” / “Clica naquele X vermelho.” / “Passa o mouse por cima e clica em Dispensar.” | The window is gone, or the screen did not change at that spot since the picture. Codex or Claude looks at the screen and uses the real mouse for what is only drawn. It also picks from the right button’s menu and closes notifications. |
| “Clica nos filtros.” / “Baixa o contrato.” | The control is looked for when it is not called by the name you said. With three Download buttons and no row given, Flux asks which. |
| “Deixa a sala pronta pra ver um filme.” | One of your Shortcuts plainly does that. One that sends, deletes or buys runs only when you asked for it. |
| “Onde paramos?” | Local task history contains a relevant request and outcome. |
| “Vou te ensinar a publicar no blog.” … “Terminei de ensinar.” | Flux writes down the names of the buttons and menu items you click, and nothing you type. Replayed with “usa a habilidade …”, it presses each control only when exactly one with that name is there, and asks before anything that sends, deletes, publishes or pays. |
| “Quando o download terminar, me avisa.” | A new file in Downloads is complete. Flux tells you, opens the folder, or opens the file you named, and never runs any other action later. |
| “Pesquisa em segundo plano: …” | The question goes to a separate read-only session, and you can keep talking meanwhile. |
| “Lembra que prefiro respostas curtas.” / “Esquece Jabuti.” | The note is written in plain Markdown in `~/FluxVault`, and nothing in memory authorizes an action. |

The Flux 2.0 guides, in Portuguese, list every phrase: [Flux 2.0](docs/Flux-2.0.md) and [Memória](docs/Memoria-2.0.md).

The app also supports named buttons, browser tabs, voice notes, video controls, personal spelling corrections and reusable local routines. Coverage varies with what each app exposes through Accessibility.

## Build on macOS

This is a source release for developers. Use an Apple Silicon Mac with macOS 26 or later, Xcode 27, the Metal toolchain and XcodeGen. Apple Intelligence powers the macOS model. Some visual features require macOS 27.

```sh
git clone https://github.com/paulomoguerra/Flux.git
cd Flux
brew install xcodegen
xcodebuild -downloadComponent MetalToolchain
./script/build_and_run.sh
```

The first build resolves Swift packages and compiles MLX. The project uses local ad hoc signing by default. Run `zsh Scripts/generate.sh` to regenerate the Xcode project from [project.yml](project.yml) and [the dependency lockfile](Config/Package.resolved). For a local Release build, run `zsh Scripts/build.sh Release`. The app appears under `DerivedData/Build/Products/Release/`.

Install [Cua Driver](https://cua.ai/driver) for desktop control. Grant the driver Accessibility and Screen Recording in macOS when needed. Flux needs microphone access for speech. Some custom hotkeys need Input Monitoring. Rebuilding with a different signing identity may require granting permissions again.

## Choose how to run it

- **Speech** — Cohere Transcribe 2.0 by default, on the Mac. In invented Portuguese sentences, half of them with English words, it got 7.7% of the words wrong, against 10.8% for Whisper and 15.2% for Parakeet, and writes about 0.4 s after you stop. It downloads 2.4 GB the first time. Cohere Nano (0.5 GB), live macOS transcription, Parakeet or Whisper Large v3 Turbo can be chosen instead. Spoken replies in Portuguese use `espeak-ng`. With live macOS transcription, **Portuguese and English** adds a second pass with Whisper at the end of each sentence: about 0.4 s more and 1.6 GB of memory while in use. The separate Claude Code dictation option sends speech to Anthropic.
- **Decisions** — Use the macOS model or a local Ollama model. For cloud assistance, sign in to the Claude Code or Codex CLI and select it in Settings. The optional Decisions API has separate billing.
- **Desktop** — Cua Driver inspects the active window and operates controls. Optional local visual pointing uses the Ollama model `qwen3-vl:2b-instruct`.
- **Personality** — `~/FluxVault/Soul.md` says how Flux talks with Codex or Claude: tone, humor, when to disagree. Edit it and the next request follows it, or leave it empty to turn it off. It changes the manner and never the rules. It goes along with every request, so put nothing private in it.
- **Method** — `~/FluxVault/Agents.md`, on the same terms, says how Flux works: look at the calendar before booking, finish the sum, when to ask. In blind comparisons it helped more than the personality did.
- **Apple apps, optional** — Settings › Privacy connects Flux to [iMCP](https://github.com/mattt/iMCP), a free app that gives out contacts, message history, received mail, photos, music, weather, maps, calls and more. It is off until you turn it on, and iMCP only gives the services you turn on there.
- **Memory** — Flux remembers facts you tell it and routines that worked. The conversation journal and app activity are off until you turn them on. These are plain files on your Mac, most of them Markdown in `~/FluxVault`, and you can turn each one off in Settings. Recent tasks are kept in memory while Flux is open.

## Privacy

**Flux sends its authors nothing unless you choose to.** There is no account, and usage data is off by default.

- **Anonymous usage data, optional.** You can turn on **Share anonymous usage data** in Settings › Privacy to help improve Flux. It sends which features and kinds of action Flux used, which AI you chose (local, Claude or Codex), whether it worked, an error code, the time it took, and the Flux and macOS versions. It never sends what you say or write, names of people, names of the apps Flux acted on, screens or files. An identifier made at each launch groups one session and is never saved, so sessions cannot be linked to each other. The [receiver](server) refuses anything that does not have the shape of a code, does not store IP addresses, and deletes the data after 90 days. It runs on Vercel and Neon, which handle the connection like any web host. Turning the switch off stops it at once and discards what was waiting.
- **On your Mac.** Facts you tell Flux and routines it learns are kept by default, only on this Mac. With the journal on, the last ten turns are saved too, so a follow-up works after a restart. The journal, app activity and the technical log are off by default. The technical log holds only event types, counts, durations and status codes, for 14 days. Turning it off deletes it.
- **The tools it starts.** Cua Driver sends usage reports to its makers by default. Flux turns them off with `cua-driver telemetry disable` the first time it connects. This applies to every app that uses the driver on your Mac. If you turned the reports on yourself with `cua-driver telemetry enable`, Flux leaves your choice alone. Flux also starts Claude Code and Codex with their analytics off.
- **Watching a window.** When you ask Flux to tell you about a window, it reads that window's text every few seconds until it happens, you say “para de vigiar”, or 2 hours pass. The text stays in memory on your Mac and goes to no model.
- **What leaves your Mac.** Only what your choices send. If you pick Claude Code, Codex or the Decisions API, that provider receives your request and what it needs from the screen, such as interface labels, screenshots or article excerpts, under its own terms. A request to correct a text that Flux wrote takes that text along. With iMCP on, what Flux reads there to answer you goes to that provider too. Sharing memories and earlier conversation is a separate setting, off by default. With it on, each request also takes the last ten turns, the text waiting in the message field and, for orders, up to 40 rows of the window in front (the names and text Flux reads there), so the model can choose and press in one answer. Chats, mail, banks, passwords and assistants send only the app name. **Follow the window in use**, in Settings, is off by default too. Web searches you ask for open in your browser. Local speech models are downloaded from Hugging Face on first use.

## Before enabling continuous listening

Explicit commands can send messages or change files without a second confirmation. Start with push-to-talk in a test window. Use **Control + Option + Escape** to stop. The optional speaker filter can make mistakes, especially with noise and recorded voices.

If you turn the journal on, it contains actual conversation text. Keep it out of bug reports.

## Project guide

- [Voice and speaker verification](Flux/Audio)
- [Command execution and model integrations](Flux/Engine)
- [Task memory and learning](Flux/Memory)
- [macOS interface](Flux/UI)
- [Tests](FluxTests) and [isolated practice app](Scripts/dev/gym)
- [Credits and third-party software](docs/CREDITS.md)

## License and credit

Created by [Paulo Mateus](https://github.com/paulomoguerra) and the Flux contributors. The [MIT License](LICENSE) allows commercial use, modification and redistribution. Keep its copyright and permission notice with copies or substantial portions of the code. The bundled fonts retain their [SIL Open Font License notices](Flux/Resources/Fonts). The [icon](Flux/Resources/AppIcon-LICENSE.txt) is available under CC0. External tools, services and model weights have their own terms.
