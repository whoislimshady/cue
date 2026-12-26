#!/bin/bash
# Installs Cue, step by step:   bash install.sh
# Run it again at any time. It skips what's already done.
#   --yes       don't ask, use the suggested answers
#   --no-model  don't download an AI model
set -euo pipefail
cd "$(dirname "$0")"

model="qwen3.5:4b"
yes=0 get_model=1
for option in "$@"; do
  case "$option" in
    --yes) yes=1 ;;
    --no-model) get_model=0 ;;
    *) sed -n '2,5p' "$0"; exit 1 ;;
  esac
done

# Dark blue, but only where colors work.
if [ -t 1 ] && [ -z "${NO_COLOR:-}" ]; then blue=$'\033[1;97;48;5;18m' accent=$'\033[38;5;69m' off=$'\033[0m'
else blue='' accent='' off=''; fi
step() { printf '\n%s %s %s  %s%s%s\n' "$blue" "${1%%  *}" "$off" "$accent" "${1#*  }" "$off"; }
good() { printf '  \033[32m✓\033[0m %s\n' "$*"; }
info() { printf '    %s\n' "$*"; }
fail() { printf '  \033[31m✗\033[0m %s\n' "$1"; shift; for line in "$@"; do info "$line"; done; exit 1; }
ask() {  # ask "question": yes unless you say no
  [ "$yes" = 1 ] && return 0
  [ -t 0 ] || return 1
  local answer
  read -r -p "    $1 [Y/n] " answer
  [[ ! "$answer" =~ ^[Nn] ]]
}

printf '\n%s                                      %s\n%s   Cue   talk to your Mac     %s\n%s                                      %s\n' "$blue" "$off" "$blue" "$off" "$blue" "$off"
step "1 of 5  Checking this Mac"
major="$(sw_vers -productVersion | cut -d. -f1)"
[ "$major" -ge 13 ] || fail "Cue needs macOS 13 or newer. This is $(sw_vers -productVersion)."
good "macOS $(sw_vers -productVersion)"
xcrun --find swiftc >/dev/null 2>&1 || fail "Apple's developer tools are missing." \
  "Run this, finish the installation, then start again:" "xcode-select --install"
good "Developer tools"

step "2 of 5  Keeping permissions after updates"
if [ -n "$(security find-identity -p codesigning | grep -E '"Screen Agent"|Apple Development' || true)" ]; then
  good "A signing certificate is there"
elif [ "$yes" = 1 ] || [ ! -t 0 ]; then
  info "Skipped: a certificate is only made when you say yes to it yourself."
else
  info "macOS forgets Cue's permission after every update, unless the app is"
  info "signed with a certificate. I can make one that's only for this Mac. It goes in"
  info "your login keychain, under the name “Screen Agent”. If macOS then asks whether"
  info "codesign may use it, enter your Mac password and click Always Allow."
  if ask "Make the certificate?"; then
    if bash make-certificate.sh; then good "Made the certificate"
    else info "That didn't work. Cue still works, but asks again after an update."; fi
  else
    info "Fine. You'll need to give the permission again after each update."
  fi
fi

step "3 of 5  Building Cue"
info "This takes about a minute."
log="$(mktemp)"
trap 'rm -f "$log"' EXIT
if ! NO_OPEN=1 bash build.sh >"$log" 2>&1; then
  tail -20 "$log"
  fail "The build failed. The messages above say why. Your old version is still there."
fi
app="$(sed -n 's/^Installed //p' "$log")"
good "Installed $app"

step "4 of 5  Getting an AI"
if ! command -v ollama >/dev/null && [ ! -d /Applications/Ollama.app ]; then
  info "The AI runs on this Mac, in a free app called Ollama. It isn't installed yet."
  info "Get it from https://ollama.com/download/mac, open it once, then run this again."
else
  good "Ollama is installed"
  up() { curl -fsS -m 3 http://127.0.0.1:11434/api/version >/dev/null 2>&1; }
  if ! up; then
    open -ga Ollama
    for _ in $(seq 20); do up && break; sleep 1; done
  fi
  if ! up; then
    info "Ollama doesn't answer. Open it from Applications, then run this again."
  elif curl -fsS http://127.0.0.1:11434/api/tags | grep -q "\"$model\""; then
    good "The model $model is there"
  elif [ "$get_model" = 1 ] && ask "Download the model $model (about 3.4 GB)?"; then
    free="$(df -g "$HOME" | awk 'NR==2 {print $4}')"
    [ "$free" -ge 6 ] || fail "Not enough space: $free GB free, and this needs 6."
    pull=ollama
    command -v ollama >/dev/null || pull=/Applications/Ollama.app/Contents/Resources/ollama
    "$pull" pull "$model" || fail "The download stopped. Run this again and it goes on from there."
    good "Downloaded $model"
  else
    info "Skipped. You can download it later in Cue's setup."
  fi
fi

step "5 of 5  Opening Cue"
shortcut="$HOME/Desktop/Cue"
if [ -e "$shortcut" ] || [ -L "$shortcut" ]; then
  good "The shortcut on your Desktop is there"
elif ask "Put a Cue shortcut on your Desktop?"; then
  if ln -s "$app" "$shortcut"; then good "Added a shortcut to your Desktop"
  else info "I couldn't add the shortcut. Drag $app to the Dock instead."; fi
fi
open "$app"
good "It's open"
info "Its setup page shows what's left: the Accessibility permission, which only you"
info "can give, and the microphone if you want to talk to it."
info "Then press Option+Space in any app and say what you want."
info "Shift+Option+Space, or a click on its menu bar icon, opens and closes it."
