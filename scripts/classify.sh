#!/usr/bin/env bash
# GitHub 주소(또는 owner/repo)를 받아 "이 저장소를 어떤 경로로 설치할 수 있는지"를 판정한다. 설치는 하지 않는다.
#
#   bash scripts/classify.sh https://github.com/owner/repo
#   bash scripts/classify.sh owner/repo [--ref <브랜치|태그|커밋>]
#
# 판정 (효율적인 순서 — 위로 갈수록 한 줄로 끝난다):
#   A  스킬 CLI 로 바로 설치   skills.list 에 한 줄.  `npx skills add owner/repo` 가 SKILL.md 를 찾는다
#   B  깊은 경로의 스킬        skills.list 에 한 줄 + 태그 full-depth.  기본 탐색은 못 찾고 --full-depth 가 찾는다
#   C  도구 쪽 설치기가 설치   tools.list 에 한 줄.  스킬 CLI 가 못 찾는 위치의 스킬이나 npm/pip/cargo 패키지·설치 스크립트
#   D  설치할 것 없음(참고용)  CATALOG.md 에만 적는다.  SDK·앱·튜토리얼. SKILL.md 가 없거나 설치기가 없다
# 스킬 CLI 가 찾는 개수가 저장소의 SKILL.md 개수보다 적으면 "일부만"이라고 알린다(찾지 못한 경로를 출력).
#
# 이 저장소가 쓰는 스킬 CLI 버전(manifest/skills-cli.version)으로 확인하고, 저장소는 얕게 받아 임시 폴더에서만 읽는다.
# 받은 코드는 실행하지 않는다. 판정은 "설치 가능"이지 "안전함"이 아니다 — 추가하기 전에 스크립트와 SKILL.md 를 읽어야 한다.
set -euo pipefail
source "$(dirname "${BASH_SOURCE[0]}")/lib.sh"

arg=""; REF=""
while [ $# -gt 0 ]; do
  case "$1" in
    --ref) shift; REF="${1:-}" ;;
    -h|--help) sed -n '2,/^set -euo/p' "$0" | sed '$d' | sed 's/^# \{0,1\}//'; exit 0 ;;
    -*) die "unknown option: $1 (see --help)" ;;
    *) arg="$1" ;;
  esac
  shift
done
[ -n "$arg" ] || die "usage: classify.sh <github-url|owner/repo> [--ref <ref>]"

# 주소 정리: https://github.com/o/r(.git)(/tree/...) , git@github.com:o/r.git , o/r
slug="$arg"
slug="${slug#git@github.com:}"; slug="${slug#https://github.com/}"; slug="${slug#http://github.com/}"; slug="${slug#github.com/}"
slug="$(printf '%s' "$slug" | sed -E 's#^([^/]+/[^/]+).*#\1#; s#\.git$##')"
[[ "$slug" =~ ^[A-Za-z0-9_.-]+/[A-Za-z0-9_.-]+$ ]] || die "GitHub 저장소 주소를 알아보지 못했습니다: $arg"
command -v git >/dev/null 2>&1 || die "git 이 필요합니다"
command -v npx >/dev/null 2>&1 || die "npx 가 필요합니다 (Node.js 22.20+). bash bootstrap.sh --prereqs-only 로 설치하세요"

work="$(mktemp -d)"; trap 'rm -rf "$work"' EXIT
repo="$work/repo"
info "$slug 를 얕게 받습니다 (읽기 전용 분석)"
cargs=(--depth 1 --quiet); [ -z "$REF" ] || cargs+=(--branch "$REF")
GIT_LFS_SKIP_SMUDGE=1 git clone "${cargs[@]}" "https://github.com/$slug.git" "$repo" 2>/dev/null \
  || die "받지 못했습니다: https://github.com/$slug (없는 저장소이거나 비공개일 수 있습니다)"
sha="$(git -C "$repo" rev-parse HEAD)"
printf '    커밋 %s (%s)\n' "${sha:0:12}" "$(git -C "$repo" log -1 --format=%cs)"

# 저장소 안의 SKILL.md (파일 이름 대소문자 구분: 스킬 CLI 가 보는 것은 SKILL.md)
# (맥의 기본 bash 3.2 에는 배열 읽기 내장 명령이 없어 while read 로 채운다)
fill() { local __n="$1" __l; eval "$__n=()"; while IFS= read -r __l; do [ -z "$__l" ] || eval "$__n+=(\"\$__l\")"; done; }
fill skill_files < <(cd "$repo" && find . -name SKILL.md -not -path './.git/*' -not -path '*/node_modules/*' | sed 's#^\./##' | sort)
fill lower_files < <(cd "$repo" && find . -iname 'skill.md' -not -name SKILL.md -not -path './.git/*' -not -path '*/node_modules/*' | sed 's#^\./##' | sort)
# SKILL.md 마다 이름(frontmatter 의 name:, 없으면 폴더 이름)을 뽑는다. 스킬 CLI 가 찾은 이름과 대조해 "못 찾는 것"만 추린다.
skill_name_of() {
  local n; n="$(sed -n 's/^name:[[:space:]]*//p' "$repo/$1" | head -1 | tr -d '\r"'"'"'')"
  [ -n "$n" ] || n="$(basename "$(dirname "$1")")"
  printf '%s' "$n"
}

# 스킬 CLI 가 실제로 찾는 스킬 (빈 HOME 에서 --list). 출력의 이름 줄만 뽑는다.
discover() {  # discover [추가 인자…]
  local h="$work/home"; mkdir -p "$h"
  HOME="$h" NO_COLOR=1 npx -y "$SKILLS_CLI" add "$repo" --list "$@" 2>&1 \
    | sed -E 's/\x1b\[[0-9;]*[A-Za-z]//g' \
    | grep -E '^[|│]    [A-Za-z0-9_.:-]+[[:space:]]*$' | sed -E 's/^[|│]    //; s/[[:space:]]+$//' | sort -u || true
}
fill found < <(discover)
fill found_deep < <(discover --full-depth)

# 도구 쪽 설치기 단서 (실행하지 않고 파일만 본다)
hints=()
if [ -f "$repo/package.json" ]; then
  pj="$repo/package.json"
  pname="$(sed -n 's/^[[:space:]]*"name"[[:space:]]*:[[:space:]]*"\([^"]*\)".*/\1/p' "$pj" | head -1)"
  if grep -q '"bin"' "$pj"; then hints+=("npm 패키지 ${pname:-?} 에 bin 이 있다 → tools.list: npm install -g ${pname:-<이름>}@<버전>"); fi
fi
if [ -f "$repo/pyproject.toml" ] && grep -qE '^\[project\.scripts\]|^\[tool\.poetry\.scripts\]' "$repo/pyproject.toml"; then
  hints+=("파이썬 패키지에 실행 파일(scripts)이 있다 → tools.list: uv tool install <이름>==<버전>")
fi
if [ -f "$repo/Cargo.toml" ] && grep -q '^\[\[bin\]\]\|^\[package\]' "$repo/Cargo.toml"; then
  hints+=("Rust 크레이트다 → 릴리스 바이너리가 있으면 scripts/fetch-verified.sh 로 설치기를 받는다")
fi
for f in install.sh scripts/install.sh install; do
  [ -f "$repo/$f" ] && hints+=("설치 스크립트 $f 가 있다 → 읽어 본 뒤 scripts/fetch-verified.sh <url> <sha256> 로만 실행")
done
if grep -rqiE 'install[[:space:]]+--skills|skills[[:space:]]+install' "$repo/README.md" "$repo/docs" 2>/dev/null; then
  hints+=("README 에 '… install --skills' 류 명령이 있다 → 도구를 설치한 뒤 그 명령으로 스킬을 넣는 방식(tools.list)")
fi
licf="$(cd "$repo" && ls LICENSE* COPYING* 2>/dev/null | head -1 || true)"

echo
n_files=${#skill_files[@]}; n_found=${#found[@]}; n_deep=${#found_deep[@]}
printf '  SKILL.md 파일     : %d개\n' "$n_files"
[ ${#lower_files[@]} -eq 0 ] || printf '  소문자 skill.md   : %d개 (%s …) — 스킬 CLI 는 SKILL.md 만 본다. 보통 에이전트용 설정 안내서이지 설치용 스킬이 아니다\n' "${#lower_files[@]}" "${lower_files[0]}"
printf '  스킬 CLI 가 찾음  : %d개 (기본 탐색), %d개 (--full-depth)\n' "$n_found" "$n_deep"
printf '  라이선스 파일     : %s\n' "${licf:-없음}"

verdict=D
if [ "$n_found" -gt 0 ]; then verdict=A
elif [ "$n_deep" -gt 0 ]; then verdict=B
elif [ ${#hints[@]} -gt 0 ]; then verdict=C
fi
echo
case "$verdict" in
  A) printf '%s판정 A — 스킬 CLI 로 바로 설치됩니다.%s\n' "$C_GREEN" "$C_RESET" ;;
  B) printf '%s판정 B — 깊은 경로에 있어 --full-depth 가 필요합니다.%s\n' "$C_GREEN" "$C_RESET" ;;
  C) printf '%s판정 C — 스킬 CLI 로는 안 되고, 도구 쪽 설치기로 설치해야 합니다.%s\n' "$C_YELLOW" "$C_RESET" ;;
  D) printf '%s판정 D — 설치할 스킬도 설치기도 없습니다(참고용).%s\n' "$C_RED" "$C_RESET" ;;
esac

if [ "$verdict" = A ] || [ "$verdict" = B ]; then
  list=("${found[@]}"); [ "$verdict" = B ] && list=("${found_deep[@]}")
  printf '  스킬 CLI 가 찾는 스킬: %s\n' "$(printf '%s, ' "${list[@]}" | sed 's/, $//')"
  # 찾은 이름과 SKILL.md 를 대조해 못 찾는 것만 추린다.
  missing=(); selfdev=0
  for f in "${skill_files[@]}"; do
    nm="$(skill_name_of "$f")"
    printf '%s\n' "${list[@]}" | grep -qxF -- "$nm" || missing+=("$f")
  done
  for n in "${list[@]}"; do
    for f in "${skill_files[@]}"; do
      [ "$(skill_name_of "$f")" = "$n" ] && case "$f" in .claude/*|.cursor/*|.codex/*|.agents/*|*/.claude/*|*/.cursor/*|*/.codex/*|*/.agents/*) selfdev=1 ;; esac
    done
  done
  if [ "${#missing[@]}" -gt 0 ]; then
    printf '  %s일부만:%s SKILL.md %d개 중 %d개를 찾지 못합니다:\n' "$C_YELLOW" "$C_RESET" "$n_files" "${#missing[@]}"
    printf '%s\n' "${missing[@]}" | head -12 | sed 's/^/    - /'
    [ "${#missing[@]}" -le 12 ] || printf '    … 외 %d개\n' "$((${#missing[@]} - 12))"
    printf '    (같은 이름이 이미 다른 경로에서 잡혔거나, 에이전트 폴더(.cursor/.codex 등) 안의 복사본이면 CLI 가 건너뜁니다)\n'
  fi
  if [ "$verdict" = A ] && [ "$n_deep" -gt "$n_found" ]; then
    printf '  %s참고:%s --full-depth 로는 %d개를 더 찾습니다(%d개). 필요하면 skills.list 에 full-depth 태그를 쓰되, 이름이 겹치는 복사본이 아닌지 확인하세요.\n' "$C_YELLOW" "$C_RESET" "$((n_deep - n_found))" "$n_deep"
  fi
  if [ "$selfdev" = 1 ]; then
    printf '  %s주의:%s 찾은 스킬 일부가 이 저장소 자체의 개발용 폴더(.claude/skills 등)에 있습니다. 그 프로젝트를 개발할 때만 쓰는 스킬일 수 있으니, 설명을 읽고 쓸 것만 이름으로 골라 넣으세요.\n' "$C_YELLOW" "$C_RESET"
  fi
  tagline="$([ "$verdict" = B ] && echo 'full-depth,' )"
  names="*"; [ "${#list[@]}" -le 4 ] && names="$(printf '%s,' "${list[@]}" | sed 's/,$//')"
  echo
  echo "  skills.list 에 넣을 줄(설명·태그는 직접 채우세요):"
  printf '    %s#%s | %s | %stag1,tag2 | 한 줄 설명\n' "$slug" "$sha" "$names" "$tagline"
  echo "  넣기 전에: 설치될 SKILL.md 와 scripts/ 를 읽고, 같은 이름의 기존 스킬과 겹치지 않는지 확인하세요."
fi
if [ ${#hints[@]} -gt 0 ] && [ "$verdict" != A ] && [ "$verdict" != B ]; then
  echo "  도구 쪽 설치 단서:"; printf '    - %s\n' "${hints[@]}"
elif [ ${#hints[@]} -gt 0 ]; then
  echo "  참고 — 도구 쪽 설치 단서도 있습니다:"; printf '    - %s\n' "${hints[@]}"
fi
if [ "$verdict" = C ] && [ "$n_files" -gt 0 ]; then
  echo "  SKILL.md 는 있으나 스킬 CLI 가 찾지 못하는 위치입니다:"; printf '%s\n' "${skill_files[@]}" | head -8 | sed 's/^/    - /'
fi
if [ "$verdict" = D ]; then
  echo "  → skills.list/tools.list 에 넣지 않고 CATALOG.md 에 '참고용(설치하지 않음)'으로만 적으세요."
fi
echo
printf '효율 순서: A(한 줄) > B(한 줄 + 태그) > C(설치 명령 작성·검증 필요) > D(적기만).\n'
