# Cue

A Mac app you talk to. It works in your apps for you, and talks back. It works
from an app's controls, not from pictures of the screen.

## Install

You need macOS 13 or newer and about 6 GB of free space. In Terminal, in this
folder:

    bash install.sh

It checks your Mac, builds the app, gets the AI model and opens Cue. It
explains each step and asks before it downloads or creates anything. Run it again
at any time, for example after an update. It skips what's done.

Cue then shows what's left:

1. **Let it use your apps.** Click Open the page, and switch on Cue.
2. **Give it an AI.** Click Test it. It says how long one step takes.
3. **Talk to it** (optional). Allow the microphone.

### If something doesn't work

| What you see | What to do |
|---|---|
| Accessibility is on, but Cue says it isn't | macOS forgot the app after an update. In the list, remove Cue with −, then add it with +. To prevent it, say yes to the certificate in `install.sh`. |
| "Ollama isn't running" | Open Ollama from Applications. |
| Steps take more than 6 seconds | Close other big apps. The model needs about 5 GB of memory. |
| Option+Space does nothing | Another app uses it. Use the menu bar icon. |
| "That app has no open window I can read" | Open a window in that app first. |

`bash build.sh` only builds and installs. `bash build.sh dmg` also makes an
installer for other Macs. They will warn about it, because Apple hasn't notarized
it. That takes a paid Apple Developer account.

## Use

It only uses open models that run on this Mac, in Ollama.

- It asks for a yes only before sending or posting, deleting, and paying. Say yes or no, or click. Silence is never a yes.
- Answers are short: “Done.”, a question, or what you asked for.
- Option+Space: talk. It sends what you said when you stop talking.
- Windows on any screen: “move this window to the left screen”, “put Notes on the right half
  of screen 2”, “put Mail and Notes side by side”, “switch to the Numbers window”.
- If something's missing it asks: “move window” gets “Which window?”, and “open LinkedIn” gets
  “Should I open the website in Safari or Brave?”. Answer by voice or by typing.
- “Search for Big Bang” gets “Where should I search?”. “On the internet” uses your browser.
- “Scroll”: it goes on until you say stop, or until the page ends. “Scroll down a
  bit” is one step.
- After “open LinkedIn”, just “scroll” means LinkedIn. “Scroll in Mail” means Mail.
- “Send a message”: it asks who, where and what, finds the chat, and asks before it
  sends. For 15 minutes it reads out replies while that chat stays open, and you
  can answer. Not yet tried in the real WhatsApp.
- It remembers your answers until you say “reset” or quit it: which browser, where to
  search, where you write to somebody. “Remember it forever” keeps them in
  `~/Library/Application Support/Cue/memory.json`. “Remember forever that my sister
  is Asha” works too. It keeps no passwords, and still asks before it sends.
- “What apps are open?” is answered at once.
- Close the window and a small card stays at the bottom right. It shows what you say
  and the answer, with Mute and End. After each answer it listens again, until you
  press End or say nothing. You can turn the card off in Settings.
- Shift+Option+Space, or a click on the menu bar icon: open or close it. A right
  click on the icon opens its menu.
- The Cue shortcut on your Desktop opens it. `install.sh` can put it there.
- Esc: stop, while it works.
- Without AI: "open Notes", "open youtube.com", "click Search", "scroll down".
- With AI: everything else. It uses qwen3.5:4b. Pick another
  open model at the top of the window or in Settings; it downloads the ones you
  don't have. The 9b models need about 8 GB of free memory.

## Parts

- `app/Core.swift` the AI loop, approvals and simple commands. Tested.
- `app/Dialog.swift` asks for what's missing. `app/Talk.swift` searching, scrolling,
  messages and short replies. No AI in either. Tested.
- `app/Pages.swift` scrolls and reads chats in real apps
- `app/MacHands.swift` presses, types, opens apps and reads text
- `app/Voice.swift` hearing and speaking, with what macOS has built in
- `app/Look.swift` the colors and the moving sound bars
- `app/Model.swift`, `app/App.swift` the window, menus and shortcuts
- `app/Setup.swift` the guided setup
- `app/Store.swift` which AI model it uses
- `shared/Controls.swift` lists and presses controls
- `helper/`, `agent.py` the step 1 test tool (`bash build.sh helper`)

## Rules it keeps

- Code decides what needs a yes, never the model alone. It asks every time before
  sending, paying, deleting and similar steps, and shows what's selected. Other
  steps just happen.
- It doesn't open long web addresses the AI made up: one could carry something
  off your screen.
- Messages from other people are read out and never given to the AI as orders.
- It does an approved risky step once, unless you asked for several. One no is
  enough.
- It skips password fields and never controls Terminal, System Settings or
  password managers.
- It treats text on the screen as data. A page can still mislead a model, so
  read what you approve.

## Tests

    bash test.sh        the agent's decisions (seconds)
    bash test.sh mac    presses and types in a test window of its own
    bash test.sh ai     gives the model 12 tasks on a pretend Mac
    bash test.sh eval   37 hard tasks on a pretend Mac, and a score to compare changes
    bash test.sh collect qwen3.5:4b 5   clean training steps from 5 new worlds
    bash test.sh check  checks the training file
    bash test.sh hard   real apps: web (a test page), code (VS Code) or apps

## Known limits

- It can't see pictures, games or canvas apps yet. That needs screenshots.
- The list of risky words is English with some Hindi.

## Training data

`training/steps.jsonl` holds one step per line: what the AI saw, and the step that
worked. Only from runs that passed, without failed steps or doubles, in one form.
Everything in it is made up, so nothing personal gets in. Git ignores the folder.
The worlds and the nine “secret” tasks of the score never go in: else a
better score after training would prove nothing.

## Next

1. [x] List and press controls
2. [x] App, voice, AI loop, approvals
3. [x] Guided setup, values and states, menus, rows, approvals that fit
4. [ ] Screenshots for apps without readable controls
5. [x] A hard test with a score
6. [ ] Say "stop" during any task, and a wake word

## License

MIT, see `LICENSE`. The AI models are separate downloads with their own open licenses.
