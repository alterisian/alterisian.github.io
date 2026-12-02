#!/usr/bin/env bash
# Checks the toolchain (Ruby, Node, gems, Playwright, Chromium), then tests every URL in urls.txt.
# Anything missing is installed inside this folder only. Only Ruby and Node must already exist.
#
#   ./run.sh            ask permission, check/install, run
#   ./run.sh --yes      skip the question
#   ./run.sh --setup    force a reinstall of the Playwright driver and Chromium
#   ./run.sh --with-deps  also install Chromium's system libraries (uses sudo; for CI)
set -euo pipefail
cd "$(dirname "$0")"

# project-local node (if we had to install one) and browsers
export PATH="$PWD/node_modules/.bin:$PATH"
export PLAYWRIGHT_BROWSERS_PATH="$PWD/.browsers"

fail() { echo; echo "✗ $1"; shift; for l in "$@"; do echo "  $l"; done; exit 1; }

ASSUME_YES=0
FORCE=0
DEPS_FLAG=""
ARGS=()
for a in "$@"; do
  case "$a" in
    -y|--yes) ASSUME_YES=1 ;;
    --setup)  FORCE=1 ;;
    --with-deps) DEPS_FLAG="--with-deps" ;;
    *)        ARGS+=("$a") ;;
  esac
done

cat <<'BANNER'

Wordans image test
------------------
Checks (anything missing is installed inside this folder only):
  1. Ruby 3.0+          must already be installed
  2. Node.js 20+        a project-local Node 22 is installed if yours is older
  3. Ruby gems          playwright-ruby-client, minitest      -> ./vendor/bundle
  4. Playwright driver  version matched to the gem            -> ./node_modules
  5. Chromium           ~330 MB download on the first run     -> ./.browsers

Then it tests every URL in urls.txt:
  page URLs   loaded in headless Chromium, product images checked
  image URLs  fetched directly over HTTP

Network: the sites in urls.txt, plus npm, rubygems and cdn.playwright.dev when installing.

BANNER

if [ "$ASSUME_YES" -ne 1 ]; then
  [ -t 0 ] || fail "Not running in a terminal." "Re-run with --yes to skip the question."
  read -r -p "Proceed? [y/N] " reply
  case "$reply" in
    [yY]|[yY][eE][sS]) ;;
    *) echo "Cancelled. Nothing was changed."; exit 0 ;;
  esac
fi
echo

# 1. Ruby
echo "==> 1/5 Ruby"
command -v ruby >/dev/null 2>&1 || fail "Ruby is not installed." \
  "Install it from: https://www.ruby-lang.org/en/documentation/installation/" \
  "Ubuntu/Debian: sudo apt install ruby-full" \
  "macOS:         brew install ruby" \
  "Then run ./run.sh again."
ruby -e 'exit(Gem::Version.new(RUBY_VERSION) >= Gem::Version.new("3.0") ? 0 : 1)' \
  || fail "Ruby $(ruby -e 'print RUBY_VERSION') is too old (need 3.0+)." \
     "Upgrade from: https://www.ruby-lang.org/en/documentation/installation/"
echo "    ✓ ruby $(ruby -e 'print RUBY_VERSION')"

# 2. Node
echo "==> 2/5 Node.js"
if ! command -v node >/dev/null 2>&1 || ! command -v npm >/dev/null 2>&1; then
  fail "Node.js / npm is not installed." \
    "Install it from: https://nodejs.org/en/download" \
    "Then run ./run.sh again."
fi
if [ "$(node -p 'process.versions.node.split(".")[0]')" -lt 20 ]; then
  echo "    node $(node -v) is too old (Playwright needs 20+), installing Node 22 into ./node_modules"
  npm install --no-audit --no-fund node@22
  hash -r
fi
if [ "$(node -p 'process.versions.node.split(".")[0]')" -lt 20 ]; then
  fail "Still on Node $(node -v) after trying to install Node 22." \
    "Install Node 20+ manually from: https://nodejs.org/en/download"
fi
echo "    ✓ node $(node -v)"

# 3. Gems
echo "==> 3/5 Ruby gems"
if ! command -v bundle >/dev/null 2>&1; then
  echo "    Bundler not found, installing..."
  gem install bundler --user-install || fail "Could not install Bundler." \
    "Try: sudo gem install bundler   (or: sudo apt install ruby-bundler)"
  export PATH="$(ruby -e 'print Gem.user_dir')/bin:$PATH"
fi
bundle config set --local path vendor/bundle >/dev/null
if bundle check >/dev/null 2>&1; then
  echo "    ✓ gems installed"
else
  echo "    installing gems..."
  bundle install
fi

# 4. Playwright driver
echo "==> 4/5 Playwright driver"
PW_BIN=./node_modules/.bin/playwright
PW_VERSION="$(bundle exec ruby -rplaywright -e 'print Playwright::COMPATIBLE_PLAYWRIGHT_VERSION' 2>/dev/null || true)"
DRIVER_CHANGED=0
if [ "$FORCE" -eq 0 ] && [ -x "$PW_BIN" ] && { [ -z "$PW_VERSION" ] || [[ "$("$PW_BIN" --version 2>/dev/null)" == *"$PW_VERSION"* ]]; }; then
  echo "    ✓ $("$PW_BIN" --version)"
else
  if [ -n "$PW_VERSION" ]; then
    echo "    installing playwright@$PW_VERSION (the version the gem wants)..."
    npm install --no-audit --no-fund "playwright@$PW_VERSION"
  else
    echo "    could not detect the version the gem wants, installing latest..."
    npm install --no-audit --no-fund playwright
  fi
  DRIVER_CHANGED=1
fi

# 5. Chromium
echo "==> 5/5 Chromium"
if [ "$FORCE" -eq 0 ] && [ "$DRIVER_CHANGED" -eq 0 ] \
   && compgen -G ".browsers/chromium-*" >/dev/null \
   && compgen -G ".browsers/chromium_headless_shell-*" >/dev/null; then
  echo "    ✓ chromium installed"
else
  echo "    downloading chromium..."
  "$PW_BIN" install $DEPS_FLAG chromium
  if [ "$(uname)" = "Linux" ]; then
    echo "    If Chromium fails to start with missing libraries, run:"
    echo "      sudo ./node_modules/.bin/playwright install-deps chromium"
  fi
fi

echo
echo "==> Running tests"
exec bundle exec ruby wordans_images_test.rb ${ARGS[@]+"${ARGS[@]}"}
