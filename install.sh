#!/usr/bin/env sh
# One-click installer for MoneyPrinterTurbo on macOS and Linux.
#
# Run it from a clone:          sh install.sh
# Or without cloning first:     curl -fsSL https://raw.githubusercontent.com/RobinHegg/MoneyPrinterTurbo/main/install.sh | sh
#
# It installs uv (if missing), Python 3.11 and the locked dependencies,
# creates config.toml, adds a launcher and starts the WebUI.
# FFmpeg comes with the imageio-ffmpeg dependency, so no system FFmpeg is needed.
#
# Options (also settable as environment variables):
#   --dir PATH       Where to put the project when not run from a clone (MPT_INSTALL_DIR, default ~/MoneyPrinterTurbo)
#   --branch NAME    Branch to download (MPT_BRANCH, default main)
#   --repo URL       Git repository to download (MPT_REPO)
#   --no-start       Install only; do not start the WebUI (MPT_NO_START=1)

set -eu

MPT_REPO="${MPT_REPO:-https://github.com/RobinHegg/MoneyPrinterTurbo}"
MPT_BRANCH="${MPT_BRANCH:-main}"
MPT_INSTALL_DIR="${MPT_INSTALL_DIR:-$HOME/MoneyPrinterTurbo}"
MPT_NO_START="${MPT_NO_START:-0}"
PYTHON_VERSION="3.11"

while [ $# -gt 0 ]; do
  case "$1" in
    --dir) MPT_INSTALL_DIR="$2"; shift 2 ;;
    --branch) MPT_BRANCH="$2"; shift 2 ;;
    --repo) MPT_REPO="$2"; shift 2 ;;
    --no-start) MPT_NO_START=1; shift ;;
    -h|--help) sed -n '2,19p' "$0" 2>/dev/null | sed 's/^# \{0,1\}//'; exit 0 ;;
    *) echo "Unknown option: $1" >&2; exit 2 ;;
  esac
done

info() { printf '\033[1;34m==>\033[0m %s\n' "$*"; }
warn() { printf '\033[1;33mWarning:\033[0m %s\n' "$*" >&2; }
die() { printf '\033[1;31mError:\033[0m %s\n' "$*" >&2; exit 1; }
have() { command -v "$1" >/dev/null 2>&1; }

download() {
  # download URL OUTPUT
  if have curl; then
    curl -fsSL "$1" -o "$2"
  elif have wget; then
    wget -qO "$2" "$1"
  else
    die "curl or wget is required."
  fi
}

case "$(uname -s)" in
  Darwin|Linux) ;;
  *) die "This installer supports macOS and Linux. On Windows, run install.bat or install.ps1." ;;
esac

# 1. Find or fetch the project.
SCRIPT_DIR=""
if [ -f "$0" ]; then
  SCRIPT_DIR=$(CDPATH= cd -- "$(dirname -- "$0")" && pwd)
fi

if [ -n "$SCRIPT_DIR" ] && [ -f "$SCRIPT_DIR/pyproject.toml" ] && [ -f "$SCRIPT_DIR/webui/Main.py" ]; then
  PROJECT_DIR="$SCRIPT_DIR"
  info "Using the project in $PROJECT_DIR"
elif [ -f "$MPT_INSTALL_DIR/pyproject.toml" ] && [ -f "$MPT_INSTALL_DIR/webui/Main.py" ]; then
  PROJECT_DIR="$MPT_INSTALL_DIR"
  info "Found an existing install in $PROJECT_DIR"
  if [ -d "$PROJECT_DIR/.git" ] && have git; then
    info "Updating it with git pull"
    git -C "$PROJECT_DIR" pull --ff-only || warn "git pull failed; continuing with the files already there."
  fi
else
  PROJECT_DIR="$MPT_INSTALL_DIR"
  if [ -e "$PROJECT_DIR" ] && [ -n "$(ls -A "$PROJECT_DIR" 2>/dev/null)" ]; then
    die "$PROJECT_DIR exists and is not a MoneyPrinterTurbo folder. Choose another one with --dir."
  fi
  info "Downloading MoneyPrinterTurbo ($MPT_BRANCH) to $PROJECT_DIR"
  if have git; then
    git clone --depth 1 --branch "$MPT_BRANCH" "$MPT_REPO" "$PROJECT_DIR"
  else
    have tar || die "git or tar is required to download the project."
    TMP_ARCHIVE=$(mktemp)
    download "$MPT_REPO/archive/refs/heads/$MPT_BRANCH.tar.gz" "$TMP_ARCHIVE"
    mkdir -p "$PROJECT_DIR"
    tar -xzf "$TMP_ARCHIVE" -C "$PROJECT_DIR" --strip-components=1
    rm -f "$TMP_ARCHIVE"
  fi
fi

cd "$PROJECT_DIR"

# 2. Install uv.
if ! have uv; then
  for candidate in "$HOME/.local/bin" "$HOME/.cargo/bin"; do
    if [ -x "$candidate/uv" ]; then PATH="$candidate:$PATH"; export PATH; break; fi
  done
fi
if ! have uv; then
  info "Installing uv (Python package manager)"
  TMP_UV=$(mktemp)
  download "https://astral.sh/uv/install.sh" "$TMP_UV"
  sh "$TMP_UV"
  rm -f "$TMP_UV"
  PATH="$HOME/.local/bin:$HOME/.cargo/bin:$PATH"
  export PATH
  have uv || die "uv was installed but cannot be found. Open a new terminal and run this installer again."
fi
info "Using $(uv --version)"

# 3. Python and dependencies.
info "Installing Python $PYTHON_VERSION"
uv python install "$PYTHON_VERSION"

info "Installing dependencies (this can take a few minutes the first time)"
if ! uv sync --frozen --python "$PYTHON_VERSION"; then
  warn "Locked install failed; retrying without the lock file."
  uv sync --python "$PYTHON_VERSION"
fi

# 4. Configuration.
if [ ! -f config.toml ] && [ -f config.example.toml ]; then
  cp config.example.toml config.toml
  info "Created config.toml. Add your API keys in the WebUI under Basic Settings."
fi

# 5. Launcher.
LAUNCHER_DIR="$HOME/.local/bin"
LAUNCHER="$LAUNCHER_DIR/moneyprinterturbo"
mkdir -p "$LAUNCHER_DIR"
cat > "$LAUNCHER" <<EOF
#!/usr/bin/env sh
exec sh "$PROJECT_DIR/webui.sh" "\$@"
EOF
chmod +x "$LAUNCHER"
info "Added the launcher $LAUNCHER"
case ":$PATH:" in
  *":$LAUNCHER_DIR:"*) ;;
  *) warn "$LAUNCHER_DIR is not on your PATH. Add it, or start the WebUI with: sh \"$PROJECT_DIR/webui.sh\"" ;;
esac

if [ "$(uname -s)" = "Darwin" ]; then
  APP_COMMAND="$HOME/Desktop/MoneyPrinterTurbo.command"
  if [ -d "$HOME/Desktop" ]; then
    printf '#!/usr/bin/env sh\nexec sh "%s/webui.sh"\n' "$PROJECT_DIR" > "$APP_COMMAND"
    chmod +x "$APP_COMMAND"
    info "Added a double-click launcher on your Desktop: MoneyPrinterTurbo.command"
  fi
elif [ -d "$HOME/.local/share/applications" ] || mkdir -p "$HOME/.local/share/applications" 2>/dev/null; then
  cat > "$HOME/.local/share/applications/moneyprinterturbo.desktop" <<EOF
[Desktop Entry]
Type=Application
Name=MoneyPrinterTurbo
Comment=Generate short videos with AI
Exec=sh "$PROJECT_DIR/webui.sh"
Icon=$PROJECT_DIR/desktop/branding/icon.png
Terminal=true
Categories=AudioVideo;Video;
EOF
fi

echo
info "MoneyPrinterTurbo is installed in $PROJECT_DIR"
echo "    Start the WebUI any time with: moneyprinterturbo"
echo "    or: sh \"$PROJECT_DIR/webui.sh\""
echo

if [ "$MPT_NO_START" = "1" ]; then
  exit 0
fi

info "Starting the WebUI (press Ctrl+C to stop)"
exec sh "$PROJECT_DIR/webui.sh"
