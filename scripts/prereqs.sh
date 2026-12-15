#!/usr/bin/env bash
# 사전 프로그램 설치기. manifest/prereqs.list 의 install 필드가 부른다.
#
#   bash scripts/prereqs.sh pkg <git|curl|python3|build-tools|xz>   # 시스템 패키지 관리자로 설치
#   bash scripts/prereqs.sh node                                    # Node.js 를 ~/.local 에 설치 (manifest/node.pin, sha256 확인)
#   bash scripts/prereqs.sh verify <파일> <sha256>                  # 해시 확인만 (0 일치 / 4 다름)
#
# 종료 코드: 0 설치됨(또는 --dry-run 계획 출력), 75 이 환경에서는 자동 설치 불가(수동 명령을 출력함), 4 해시 불일치, 그 외 실패.
#
# 환경변수
#   AI_SETUP_DRY_RUN=1   실행하지 않고 할 일만 출력한다
#   테스트용: AI_SETUP_PM(apt|dnf|yum|pacman|zypper|apk|brew|windows|none), AI_SETUP_UNAME, AI_SETUP_ARCH,
#            AI_SETUP_UID, AI_SETUP_SUDO(none|sudo), AI_SETUP_MUSL=1
set -uo pipefail
source "$(dirname "${BASH_SOURCE[0]}")/lib.sh"

SKIP_EXIT=75
DRY="${AI_SETUP_DRY_RUN:-0}"
UNAME_S="${AI_SETUP_UNAME:-$(uname -s 2>/dev/null)}"
UNAME_M="${AI_SETUP_ARCH:-$(uname -m 2>/dev/null)}"

step() { printf '%s$ %s%s\n' "$C_DIM" "$*" "$C_RESET"; [ "$DRY" = 1 ] && return 0; "$@"; }
manual() {  # 자동 설치를 못 할 때: 사용자가 실행할 명령을 알리고 75 를 돌려준다.
  printf '  %s수동 설치 필요:%s %s\n' "$C_YELLOW" "$C_RESET" "$1" >&2
  [ -z "${2:-}" ] || printf '    %s\n' "$2" >&2
  return "$SKIP_EXIT"
}

# ---- 패키지 관리자 -----------------------------------------------------------
detect_pm() {
  if [ -n "${AI_SETUP_PM:-}" ]; then printf '%s' "$AI_SETUP_PM"; return; fi
  case "$UNAME_S" in
    Darwin) command -v brew >/dev/null 2>&1 && printf brew || printf none; return ;;
    MINGW*|MSYS*|CYGWIN*) printf windows; return ;;
  esac
  local pm
  for pm in apt-get dnf yum pacman zypper apk; do
    if command -v "$pm" >/dev/null 2>&1; then [ "$pm" = apt-get ] && printf apt || printf '%s' "$pm"; return; fi
  done
  printf none
}

# 패키지 이름 대응. 공백으로 구분한 목록을 출력한다. 비어 있으면 이 관리자로는 설치할 수 없다는 뜻.
pkg_names() {
  local pm="$1" want="$2"
  case "$want" in
    git)    printf git ;;
    curl)   [ "$pm" = brew ] && printf curl || printf 'curl ca-certificates' ;;
    xz)     [ "$pm" = apt ] && printf xz-utils || printf xz ;;
    python3)
      case "$pm" in pacman|brew) printf python ;; *) printf python3 ;; esac ;;
    build-tools)
      case "$pm" in
        apt)         printf build-essential ;;
        dnf|yum|zypper) printf 'gcc gcc-c++ make' ;;
        pacman)      printf base-devel ;;
        apk)         printf build-base ;;
        *)           : ;;   # brew: Xcode Command Line Tools 는 brew 로 설치하지 않는다
      esac ;;
    *) : ;;
  esac
}

# 관리자 권한 접두어를 SUDO 배열에 채운다. 못 쓰면 1.
SUDO=()
need_priv() {
  SUDO=()
  local uid="${AI_SETUP_UID:-$(id -u 2>/dev/null || echo 1000)}"
  [ "$uid" = 0 ] && return 0
  [ "$DRY" = 1 ] && { SUDO=(sudo); return 0; }       # 계획 출력은 가능하다고 보고 보여 준다
  [ "${AI_SETUP_SUDO:-}" = none ] && return 1
  command -v sudo >/dev/null 2>&1 || return 1
  if sudo -n true 2>/dev/null; then SUDO=(sudo -n); return 0; fi
  if [ -t 0 ] && [ -t 1 ]; then SUDO=(sudo); return 0; fi   # 터미널: sudo 가 비밀번호를 묻는다
  return 1
}

# (맥의 bash 3.2 는 $( ) 안의 case 문을 파싱하지 못해 함수로 뺀다)
winget_id() {
  case "$1" in
    git)     printf 'Git.Git' ;;
    curl)    printf 'cURL.cURL' ;;
    python3) printf 'Python.Python.3.13' ;;
    *)       printf '%s' "$1" ;;
  esac
}

cmd_pkg() {
  local want="${1:-}" pm names
  [ -n "$want" ] || { error "usage: prereqs.sh pkg <이름>"; return 2; }
  pm="$(detect_pm)"
  names="$(pkg_names "$pm" "$want")"
  case "$pm" in
    windows)
      manual "winget install $(winget_id "$want")" \
        "Windows(Git Bash)에서는 자동 설치하지 않습니다. WSL(Ubuntu)을 쓰면 apt 로 자동 설치됩니다." ; return ;;
    none)
      manual "패키지 관리자를 찾지 못했습니다. '$want' 를 직접 설치하세요" \
        "macOS 는 https://brew.sh 의 Homebrew 를 먼저 설치하면 자동 설치됩니다." ; return ;;
    brew)
      if [ "$want" = build-tools ]; then manual "xcode-select --install" "Xcode Command Line Tools 는 설치 창이 뜹니다. 끝난 뒤 다시 실행하세요."; return; fi
      [ -n "$names" ] || { manual "brew install $want"; return; }
      # shellcheck disable=SC2086
      step brew install $names; return ;;
  esac
  if [ -z "$names" ]; then manual "$pm 로 '$want' 를 설치하세요"; return; fi
  if ! need_priv; then
    case "$pm" in
      apt)    manual "sudo apt-get update && sudo apt-get install -y $names" "관리자 권한(root/sudo)이 없거나 비밀번호를 물을 수 없는 환경입니다. 위 명령을 직접 실행한 뒤 다시 실행하세요." ;;
      dnf|yum) manual "sudo $pm install -y $names" "관리자 권한이 필요합니다. 직접 실행한 뒤 다시 실행하세요." ;;
      pacman) manual "sudo pacman -S --noconfirm $names" "관리자 권한이 필요합니다." ;;
      zypper) manual "sudo zypper --non-interactive install $names" "관리자 권한이 필요합니다." ;;
      apk)    manual "sudo apk add $names" "관리자 권한이 필요합니다." ;;
    esac
    return
  fi
  # shellcheck disable=SC2086
  case "$pm" in
    apt)
      step ${SUDO[@]+"${SUDO[@]}"} env DEBIAN_FRONTEND=noninteractive apt-get update -qq || return $?
      step ${SUDO[@]+"${SUDO[@]}"} env DEBIAN_FRONTEND=noninteractive apt-get install -y --no-install-recommends $names ;;
    dnf|yum) step ${SUDO[@]+"${SUDO[@]}"} "$pm" install -y $names ;;
    pacman)  step ${SUDO[@]+"${SUDO[@]}"} pacman -S --noconfirm --needed $names ;;
    zypper)  step ${SUDO[@]+"${SUDO[@]}"} zypper --non-interactive install $names ;;
    apk)     step ${SUDO[@]+"${SUDO[@]}"} apk add --no-cache $names ;;
    *)       manual "$pm 로 '$want' 를 설치하세요" ;;
  esac
}

# ---- sha256 ------------------------------------------------------------------
sha256_of() {
  if command -v sha256sum >/dev/null 2>&1; then sha256sum "$1" | awk '{print $1}'
  elif command -v shasum >/dev/null 2>&1; then shasum -a 256 "$1" | awk '{print $1}'
  else return 2; fi
}
cmd_verify() {
  local f="${1:-}" want="${2:-}" got
  [ -f "$f" ] && [ -n "$want" ] || { error "usage: prereqs.sh verify <파일> <sha256>"; return 2; }
  got="$(sha256_of "$f")" || { error "sha256sum 또는 shasum 이 필요합니다"; return 2; }
  if [ "$got" = "$(printf '%s' "$want" | tr 'A-F' 'a-f')" ]; then return 0; fi
  error "sha256 이 다릅니다. 설치하지 않습니다."
  printf '  기대: %s\n  실제: %s\n' "$want" "$got" >&2
  return 4
}

# ---- Node.js -----------------------------------------------------------------
node_pin_version() { awk '$1=="version"{print $2; exit}' "$NODE_PIN"; }
node_pin_sha()     { awk -v p="$1" '$1=="sha256" && $2==p {print $3; exit}' "$NODE_PIN"; }

cmd_node() {
  local ver plat sha arch os dest url tmp
  [ -f "$NODE_PIN" ] || { error "manifest/node.pin 이 없습니다"; return 1; }
  ver="$(node_pin_version)"
  case "$UNAME_S" in
    MINGW*|MSYS*|CYGWIN*)
      manual "winget install OpenJS.NodeJS.LTS" "Windows 에서는 https://nodejs.org 의 설치 프로그램이나 winget 으로 설치한 뒤 새 터미널에서 다시 실행하세요. PowerShell 이면 node scripts\\install-skills.mjs 도 됩니다."
      return ;;
    Linux) os=linux ;;
    Darwin) os=darwin ;;
    *) manual "https://nodejs.org 에서 Node.js ${ver} 이상(22.20+)을 설치하세요"; return ;;
  esac
  case "$UNAME_M" in
    x86_64|amd64) arch=x64 ;;
    aarch64|arm64) arch=arm64 ;;
    *) manual "이 CPU($UNAME_M)용 공식 배포 파일이 없습니다. https://nodejs.org 에서 직접 설치하세요"; return ;;
  esac
  if [ "$os" = linux ] && { [ "${AI_SETUP_MUSL:-}" = 1 ] || [ -f /etc/alpine-release ] || ldd --version 2>&1 | grep -qi musl; }; then
    manual "apk add nodejs npm" "Alpine(musl)에는 공식 배포 파일이 맞지 않습니다. 패키지의 Node 버전이 22.20 이상인지 확인하세요."
    return
  fi
  plat="$os-$arch"
  sha="$(node_pin_sha "$plat")"
  [ -n "$sha" ] || { error "manifest/node.pin 에 $plat 의 sha256 이 없습니다"; return 1; }
  dest="$HOME/.local/share/ai-agent-setup/node-v$ver-$plat"
  url="https://nodejs.org/dist/v$ver/node-v$ver-$plat.tar.xz"

  if [ "$DRY" = 1 ]; then
    printf '  Node.js v%s (%s) 를 %s 에 설치합니다 (관리자 권한 불필요)\n' "$ver" "$plat" "$dest"
    printf '%s$ curl -fsSL %s%s\n' "$C_DIM" "$url" "$C_RESET"
    printf '%s$ (sha256 %s 와 일치할 때만 풀기)%s\n' "$C_DIM" "$sha" "$C_RESET"
    printf '%s$ ln -sfn %s/bin/{node,npm,npx,corepack} ~/.local/bin/ ; npm config set prefix ~/.local%s\n' "$C_DIM" "$dest" "$C_RESET"
    return 0
  fi

  if [ ! -x "$dest/bin/node" ]; then
    command -v curl >/dev/null 2>&1 || { cmd_pkg curl || return $?; }
    command -v tar  >/dev/null 2>&1 || { cmd_pkg tar  || return $?; }
    if [ "$os" = linux ] && ! command -v xz >/dev/null 2>&1; then cmd_pkg xz || return $?; fi
    tmp="$(mktemp -d)" || return 1
    # shellcheck disable=SC2064
    trap "rm -rf '$tmp'" RETURN
    printf '%s$ curl -fsSL %s%s\n' "$C_DIM" "$url" "$C_RESET"
    curl -fsSL "$url" -o "$tmp/node.tar.xz" || { error "내려받지 못했습니다: $url"; return 3; }
    cmd_verify "$tmp/node.tar.xz" "$sha" || return $?
    mkdir -p "$tmp/x" "$(dirname "$dest")" || return 1
    tar -xJf "$tmp/node.tar.xz" -C "$tmp/x" || { error "압축을 풀지 못했습니다 (xz 가 필요합니다)"; return 1; }
    rm -rf "$dest.partial"; mv "$tmp/x/node-v$ver-$plat" "$dest.partial" && mv "$dest.partial" "$dest" || return 1
  else
    printf '  이미 받아 둔 Node.js v%s 를 사용합니다: %s\n' "$ver" "$dest"
  fi

  mkdir -p "$HOME/.local/bin" || return 1
  local b
  for b in node npm npx corepack; do [ -e "$dest/bin/$b" ] && ln -sfn "$dest/bin/$b" "$HOME/.local/bin/$b"; done
  # 전역 npm 설치(npm install -g)가 Node 폴더 안이 아니라 ~/.local/bin 으로 가게 한다. 그래야 PATH 에 ~/.local/bin 만 있으면 도구가 보인다.
  PATH="$dest/bin:$PATH" "$dest/bin/npm" config set prefix "$HOME/.local" >/dev/null 2>&1 \
    || warn "npm prefix 를 ~/.local 로 바꾸지 못했습니다. npm install -g 로 깔린 도구가 PATH 에 없을 수 있습니다"
  case ":$PATH:" in
    *":$HOME/.local/bin:"*) ;;
    *) printf '  %s새 터미널에서도 쓰려면%s 셸 설정 파일(~/.bashrc 또는 ~/.zshrc)에 한 줄을 넣으세요:\n    export PATH="$HOME/.local/bin:$PATH"\n' "$C_YELLOW" "$C_RESET" ;;
  esac
  "$dest/bin/node" -v >/dev/null 2>&1 || { error "설치한 node 가 실행되지 않습니다 ($dest/bin/node)"; return 1; }
  printf '  %s✓%s Node.js %s 설치됨: %s/bin\n' "$C_GREEN" "$C_RESET" "$("$dest/bin/node" -v)" "$HOME/.local"
}

main() {
  local sub="${1:-}"; [ $# -gt 0 ] && shift
  case "$sub" in
    pkg)    cmd_pkg "$@" ;;
    node)   cmd_node "$@" ;;
    verify) cmd_verify "$@" ;;
    -h|--help|"") sed -n '2,13p' "$0"; [ -n "$sub" ] || exit 2 ;;
    *) error "알 수 없는 하위 명령: $sub"; return 2 ;;
  esac
}
main "$@"
