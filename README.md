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
- If something's missing or unclear it asks: “move window” gets “Which window?”. Answer by
  voice or by typing.
- “Hey Cue, open Notes”: turn this on in Settings or in the menu of the menu bar icon. It
  waits for those words on this Mac only. Until it hears them, nothing is kept or sent. It
  then goes back to waiting. While it works, just “stop” stops it.
- By voice, it's a conversation: it listens again after each answer, until you say “stop” or
  stay silent. While it listens, it turns other sound down, such as a video. Then it sets
  the volume back.
- “Open” and the name of any website: it finds the address and asks which browser, once.
- “Search for Big Bang” gets “Where should I search?”. With “on” and a website's name, it
  goes there and uses that website's own search. Web searches use your browser's search engine.
- “Play” something “on” an app or website: it opens that, searches there and plays the best
  result. Without a place it asks. For a movie, it looks up where it's on and offers what it
  found. It never rents or buys.
- “Scroll”: it goes on until you say stop, or until the page ends. “Scroll down a
  bit” is one step. It's about what you opened last. “Scroll in Mail” means Mail.
- “Create a post about X on” a website: it writes the post, and asks before it goes out.
  “Draft a post” leaves it there. Not yet tried on a real website.
- “Go to the budget session in” a chat app “and build a login page”: it finds that chat or
  project, types, and asks before it sends. If you don't know the name, it lists them.
- “Undo that”: takes back the last change. What was sent stays sent.
- Jobs across several apps are split into steps, and it carries over what it found.
- “Send a message”: it asks who, where and what, finds the chat, and asks before it
  sends. For 15 minutes it reads out replies while that chat stays open, and you
  can answer. Not yet tried with a real chat.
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
- Without AI: "open Notes", "open example.com", "click Search", "scroll down".
- With AI: everything else. It uses qwen3.5:4b. Pick another
  open model at the top of the window or in Settings; it downloads the ones you
  don't have. The 9b models need about 8 GB of free memory.

## Skills and connectors

**A skill** tells Cue how you want something done. It's a folder with a `SKILL.md` in it, the
same format that other assistants use, so existing skills work too:

    ---
    name: standup
    description: Writes my daily standup note
    ---
    Make a new note in Notes. The first line starts with “Done:”, the second with “Next:”.

Put yours in `~/Library/Application Support/Cue/skills/standup/SKILL.md`. Settings has a button
that opens the folder. Cue picks a skill by its description, or when you say “with the standup
skill”. A skill of yours replaces a built-in one with the same name. Add `where: website` to use it only on a website. The built-in ones are in
`skills/`, and are general on purpose: add your own for the websites and apps you use. Short
ones work best: a small model gets about 2,000 characters of it. Cue doesn't run scripts that come
with a skill.

**Notes for one website** go in the folder of the skill it belongs to: `shopping/`,
`video-playing/` or `social-media/`. A file `skills/video-playing/some-site.md` is read only when you
name that site or have it open, after the general skill. It can start with the lines
`also: other name` and `search: https://www.example.com/search?q=%s`. With the second one, Cue goes
straight to the results.
Write down what's special there: where search is, what the results look like, what to leave alone.
No websites are included.

**A connector** (an MCP server) does things without the screen. List them in
`~/Library/Application Support/Cue/connectors.json`, in the form other apps use:

    {"mcpServers": {
      "files": {"command": "npx", "args": ["-y", "some-mcp-server", "~/Documents"]},
      "tracker": {"url": "https://example.com/mcp", "headers": {"Authorization": "Bearer YOUR_KEY"}}
    }}

- Nothing is there until you add it. A connector is a program that runs with your rights and can
  use the internet, so only add what you trust. It gets the details of your request, not your screen.
- Looking things up doesn't ask. Sending, deleting, paying, inviting, changing, running
  something, and tools it doesn't know do ask, whatever the connector says about itself.
- Connectors that need a sign-in page don't work yet, only those with a key or none.

## Parts

- `app/Skills.swift` how to work in a kind of app, and your own skills. `app/Connectors.swift`

- `app/Core.swift` the AI loop, approvals and simple commands. Tested.
- `app/Dialog.swift` asks for what's missing. `app/Talk.swift` searching, scrolling,
  messages and short replies. No AI in either. Tested.
- `app/Known.swift` finds your browsers and apps, and websites by name. No website or browser
  is named in the code.
- `app/Play.swift` music and movies, `app/Rooms.swift` chats with an AI, `app/Undo.swift`,
  `app/Posts.swift` posts. `app/Plan.swift` splits big tasks into steps.
- `app/Quiet.swift` turns other sound down while it listens
- `app/Wake.swift` waits for “Hey Cue”
- `app/Pages.swift` scrolls and reads chats in real apps
- `app/MacHands.swift` presses, types, opens apps and reads text
- `app/Voice.swift` hearing and speaking, with what macOS has built in
- `app/Ears.swift` makes the raw microphones usable while another app is in a call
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
    bash test.sh eval   62 hard tasks on a pretend Mac, and a score to compare changes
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
