#!/usr/bin/env bash
# 사전 프로그램 단계(scripts/prereqs.sh, bootstrap.sh 의 사전 단계)를 검사한다.
#
#   bash scripts/test-prereqs.sh             # 오프라인 단위 검사: 가짜 OS·패키지 관리자로 "무엇을 실행할지"만 확인한다 (validate.sh 가 부른다)
#   bash scripts/test-prereqs.sh --network   # 추가로 실제 설치: 빈 HOME 에서 시스템 node 를 숨기고 Node.js 를 내려받아 설치, bun 까지 확인한다
set -uo pipefail
HERE="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
export NO_COLOR=1
NETWORK=0; [ "${1:-}" = "--network" ] && NETWORK=1
fails=0; checks=0
ok()   { checks=$((checks + 1)); printf '  ok   %s\n' "$1"; }
bad()  { checks=$((checks + 1)); fails=$((fails + 1)); printf '  FAIL %s\n' "$1"; [ -z "${2:-}" ] || printf '%s\n' "$2" | sed 's/^/       | /' | head -8; }
has()  { printf '%s' "$1" | grep -qF -- "$2"; }
P() { bash "$HERE/scripts/prereqs.sh" "$@"; }

echo "# 시스템 패키지: 관리자별 명령"
for spec in "apt:apt-get install -y --no-install-recommends curl ca-certificates" "dnf:dnf install -y curl ca-certificates" \
            "pacman:pacman -S --noconfirm --needed curl ca-certificates" "apk:apk add --no-cache curl ca-certificates" "brew:brew install curl"; do
  pm="${spec%%:*}"; want="${spec#*:}"
  out="$(AI_SETUP_DRY_RUN=1 AI_SETUP_PM=$pm AI_SETUP_UID=0 P pkg curl 2>&1)"; rc=$?
  { [ "$rc" = 0 ] && has "$out" "$want"; } && ok "$pm: $want" || bad "$pm 계획이 다릅니다 (rc=$rc)" "$out"
done
out="$(AI_SETUP_DRY_RUN=1 AI_SETUP_PM=apt AI_SETUP_UID=0 P pkg build-tools 2>&1)"; has "$out" "build-essential" && ok "apt build-tools = build-essential" || bad "build-tools" "$out"
out="$(AI_SETUP_DRY_RUN=1 AI_SETUP_PM=pacman AI_SETUP_UID=0 P pkg python3 2>&1)"; has "$out" "pacman -S --noconfirm --needed python" && ok "pacman python3 → python" || bad "pacman python3" "$out"

echo "# 시스템 패키지: 자동 설치를 못 하는 환경은 75 와 수동 명령"
out="$(AI_SETUP_PM=apt AI_SETUP_UID=1000 AI_SETUP_SUDO=none P pkg git 2>&1)"; rc=$?
{ [ "$rc" = 75 ] && has "$out" "sudo apt-get update && sudo apt-get install -y git"; } && ok "일반 사용자·sudo 없음 → 75 + 명령 안내" || bad "sudo 없음 처리 (rc=$rc)" "$out"
out="$(AI_SETUP_PM=windows P pkg git 2>&1)"; rc=$?
{ [ "$rc" = 75 ] && has "$out" "winget install Git.Git"; } && ok "Windows → 75 + winget 안내" || bad "windows 처리 (rc=$rc)" "$out"
out="$(AI_SETUP_PM=none P pkg git 2>&1)"; rc=$?
{ [ "$rc" = 75 ] && has "$out" "Homebrew"; } && ok "관리자 없음 → 75" || bad "none 처리 (rc=$rc)" "$out"
out="$(AI_SETUP_PM=brew P pkg build-tools 2>&1)"; rc=$?
{ [ "$rc" = 75 ] && has "$out" "xcode-select --install"; } && ok "macOS build-tools → xcode-select 안내" || bad "brew build-tools (rc=$rc)" "$out"

echo "# Node.js: 플랫폼별 파일과 해시 (manifest/node.pin)"
ver="$(awk '$1=="version"{print $2; exit}' "$HERE/manifest/node.pin")"
for spec in "Linux:x86_64:linux-x64" "Linux:aarch64:linux-arm64" "Darwin:x86_64:darwin-x64" "Darwin:arm64:darwin-arm64"; do
  IFS=: read -r u m plat <<<"$spec"
  want_sha="$(awk -v p="$plat" '$1=="sha256" && $2==p {print $3}' "$HERE/manifest/node.pin")"
  out="$(AI_SETUP_DRY_RUN=1 AI_SETUP_UNAME=$u AI_SETUP_ARCH=$m P node 2>&1)"; rc=$?
  { [ "$rc" = 0 ] && has "$out" "node-v$ver-$plat.tar.xz" && has "$out" "$want_sha"; } && ok "node $plat → 파일·sha256 일치" || bad "node $plat (rc=$rc)" "$out"
done
out="$(AI_SETUP_UNAME=Linux AI_SETUP_ARCH=x86_64 AI_SETUP_MUSL=1 P node 2>&1)"; rc=$?
{ [ "$rc" = 75 ] && has "$out" "apk add nodejs npm"; } && ok "Alpine(musl) → 75 + apk 안내" || bad "musl (rc=$rc)" "$out"
out="$(AI_SETUP_UNAME=Linux AI_SETUP_ARCH=armv7l P node 2>&1)"; rc=$?
[ "$rc" = 75 ] && ok "지원하지 않는 CPU → 75" || bad "armv7l (rc=$rc)" "$out"
out="$(AI_SETUP_UNAME=MINGW64_NT-10.0 P node 2>&1)"; rc=$?
{ [ "$rc" = 75 ] && has "$out" "winget install OpenJS.NodeJS.LTS"; } && ok "Windows → 75 + winget 안내" || bad "node windows (rc=$rc)" "$out"

echo "# sha256 확인"
f="$(mktemp)"; echo hello >"$f"; good="$(sha256sum "$f" 2>/dev/null | awk '{print $1}')"; [ -n "$good" ] || good="$(shasum -a 256 "$f" | awk '{print $1}')"
P verify "$f" "$good" >/dev/null 2>&1; rc=$?; [ "$rc" = 0 ] && ok "맞는 해시는 통과" || bad "verify good rc=$rc"
P verify "$f" "$(printf 'a%.0s' {1..64})" >/dev/null 2>&1; rc=$?; [ "$rc" = 4 ] && ok "다른 해시는 4 (설치하지 않음)" || bad "verify bad rc=$rc"
rm -f "$f"

echo "# bootstrap.sh 사전 단계 (--dry-run, 설치하지 않음)"
out="$(bash "$HERE/bootstrap.sh" --prereqs-only --dry-run 2>&1)"; rc=$?
{ [ "$rc" = 0 ] && has "$out" "사전 프로그램 확인" && has "$out" "사전 프로그램 단계 끝"; } && ok "--prereqs-only --dry-run" || bad "prereqs-only dry-run (rc=$rc)" "$out"
out="$(bash "$HERE/bootstrap.sh" --skills-only --dry-run 2>&1)"; has "$out" "사전 프로그램 확인" && ok "스킬 설치 앞에 사전 단계가 나온다" || bad "사전 단계 누락" "$out"
out="$(bash "$HERE/bootstrap.sh" --profile minimal --dry-run 2>&1)"
{ has "$out" "설치하지 않고 확인만" && ! has "$out" "bun"; } && ok "minimal 은 확인만 하고 선택 항목(bun 등)을 보지 않는다" || bad "minimal 사전 단계" "$out"

if [ "$NETWORK" = 1 ]; then
  echo "# 실제 설치 (네트워크): 빈 HOME, 시스템 node 숨김"
  tmp="$(mktemp -d)"; home="$tmp/home"; mkdir -p "$home"
  # node/npm/npx 가 없는 PATH. git, curl, tar, xz 등은 /usr/bin 과 /bin 에서 찾는다. (맥의 /usr/bin 에는 node 가 없다.)
  hide="/usr/bin:/bin"
  if HOME="$home" PATH="$hide" command -v node >/dev/null 2>&1; then
    echo "  skip: /usr/bin 또는 /bin 에 node 가 있어 '없는 환경'을 만들 수 없습니다"
  else
    out="$(HOME="$home" PATH="$hide" bash "$HERE/bootstrap.sh" --prereqs-only 2>&1)"; rc=$?
    if [ "$rc" = 0 ]; then ok "node 없는 환경에서 --prereqs-only 가 끝난다"; else bad "prereqs-only 실패 (rc=$rc)" "$(printf '%s' "$out" | tail -15)"; fi
    got="$(HOME="$home" PATH="$home/.local/bin:$hide" node -v 2>/dev/null || true)"
    [ "$got" = "v$ver" ] && ok "node $got 설치됨 (해시 확인 후)" || bad "node 버전이 다릅니다: '$got' (기대 v$ver)" "$out"
    pre="$(HOME="$home" PATH="$home/.local/bin:$hide" npm config get prefix 2>/dev/null || true)"
    [ "$pre" = "$home/.local" ] && ok "npm 전역 설치 경로가 ~/.local" || bad "npm prefix='$pre'"
    bunv="$(HOME="$home" PATH="$home/.local/bin:$hide" bun --version 2>/dev/null || true)"
    [ -n "$bunv" ] && ok "bun $bunv 설치됨 (npm 으로, 고정 버전)" || bad "bun 이 설치되지 않았습니다" "$out"
    out2="$(HOME="$home" PATH="$hide" bash "$HERE/bootstrap.sh" --prereqs-only 2>&1)"
    { has "$out2" "✓ node" && ! has "$out2" "→ node"; } && ok "두 번째 실행은 아무것도 다시 설치하지 않는다(멱등)" || bad "멱등 아님" "$out2"
  fi
  rm -rf "$tmp"
fi

echo
if [ "$fails" -gt 0 ]; then echo "FAILED: $fails / $checks"; exit 1; fi
echo "all $checks checks passed"
