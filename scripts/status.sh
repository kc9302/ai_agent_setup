#!/usr/bin/env bash
# 현재 환경에 설치된 사전 프로그램·스킬·도구 상태를 보여준다.
#
#   bash scripts/status.sh                 # 보기만 한다 (종료 코드 0)
#   bash scripts/status.sh --check         # "정의한 것이 정상 설치됐는가"를 판정한다. 아니면 종료 코드 1
#   bash scripts/status.sh --check --allow graft,orx   # 그 도구가 ✗ 여도 실패로 세지 않는다 (쉼표 구분)
#
# --check 의 판정 (설치 뒤에 에이전트나 CI 가 "끝났다"를 기계적으로 확인하는 용도):
#   사전 프로그램: 필수(git, curl, node)가 모두 있어야 한다. 선택(python3, build-tools, bun)은 없어도 통과(알림만).
#   도구        : tools.list 의 모든 도구가 고정한 버전으로 있어야 한다. 단 환경 때문에 못 쓰는 것은 허용한다:
#                 - claude CLI 가 없으면 `mcp` 태그 도구(Claude Code 에 MCP 서버를 등록하는 것)
#                 - Node 24.11 미만이면 paperclipai (스스로 건너뛴다)
#   스킬        : scripts/verify.sh 와 같다. 이름으로 지정한 스킬과 `*` 소스가 모두 설치돼 있어야 한다.
set -euo pipefail
source "$(dirname "${BASH_SOURCE[0]}")/lib.sh"

CHECK=0; ALLOW=""
while [ $# -gt 0 ]; do
  case "$1" in
    --check) CHECK=1 ;;
    --allow) shift; ALLOW="${1:-}" ;;
    -h|--help) sed -n '2,/^set -euo/p' "$0" | sed '$d' | sed 's/^# \{0,1\}//'; exit 0 ;;
    *) die "unknown option: $1 (see --help)" ;;
  esac
  shift
done
export PATH="$HOME/.local/bin:$PATH"
PROBLEMS=()
allowed() { case ",$ALLOW," in *",$1,"*) return 0 ;; esac; return 1; }

info "prerequisites (manifest/prereqs.list)"
while IFS= read -r -u 3 line; do
  split_fields "$line"
  name="${FIELDS[0]}"; check="${FIELDS[1]}"; tags="${FIELDS[3]:-}"
  if bash -c "$check" 2>/dev/null; then printf '  %s✓%s %s\n' "$C_GREEN" "$C_RESET" "$name"
  elif has_tag "$tags" optional; then printf '  %s↷%s %s (선택, 없음)\n' "$C_YELLOW" "$C_RESET" "$name"
  else printf '  %s✗%s %s (필수)\n' "$C_RED" "$C_RESET" "$name"; PROBLEMS+=("prereq:$name"); fi
done 3< <(manifest_lines "$PREREQS_LIST")

echo
info "skills installed (npx skills list)"
if command -v npx >/dev/null 2>&1; then
  npx -y "$SKILLS_CLI" list -g 2>/dev/null || warn "npx skills list failed"
  echo
  npx -y "$SKILLS_CLI" list 2>/dev/null || true
else
  warn "npx not found"
fi

echo
info "tools (manifest/tools.list)"
node_lt_24_11() { ! node -e 'const [a,b]=process.versions.node.split(".").map(Number);process.exit(a>24||(a===24&&b>=11)?0:1)' 2>/dev/null; }
while IFS= read -r -u 3 line; do
  split_fields "$line"
  name="${FIELDS[0]}"; check="${FIELDS[1]}"; tags="${FIELDS[3]:-}"
  if bash -c "$check" 2>/dev/null; then printf '  %s✓%s %s\n' "$C_GREEN" "$C_RESET" "$name"; continue; fi
  why=""
  if allowed "$name"; then why="--allow"
  elif has_tag "$tags" mcp && ! command -v claude >/dev/null 2>&1; then why="claude CLI 없음"
  elif [ "$name" = paperclipai ] && node_lt_24_11; then why="Node 24.11 미만"
  fi
  if [ -n "$why" ]; then printf '  %s↷%s %s (%s)\n' "$C_YELLOW" "$C_RESET" "$name" "$why"
  else printf '  %s✗%s %s\n' "$C_RED" "$C_RESET" "$name"; PROBLEMS+=("tool:$name"); fi
done 3< <(manifest_lines "$TOOLS_LIST")

echo
info "skill directories"
for d in ~/.claude/skills ~/.codex/skills ~/.cursor/skills ~/.gemini/skills ~/.config/opencode/skills .claude/skills .agents/skills; do
  [ -d "$d" ] || continue
  cnt="$(find "$d" -mindepth 1 -maxdepth 1 -type d 2>/dev/null | wc -l | tr -d ' ')"
  printf '  %-32s %s skill(s)\n' "$d" "$cnt"
done

echo
if [ "$CHECK" = 1 ]; then
  info "정의한 스킬이 전부 설치됐는지 확인 (scripts/verify.sh)"
  if command -v node >/dev/null 2>&1 && command -v npx >/dev/null 2>&1; then
    bash "$(dirname "${BASH_SOURCE[0]}")/verify.sh" || PROBLEMS+=("skills")
  else
    PROBLEMS+=("skills(node/npx 없음)")
  fi
  echo
  if [ ${#PROBLEMS[@]} -gt 0 ]; then
    error "확인이 필요한 항목 ${#PROBLEMS[@]}개: ${PROBLEMS[*]}"
    printf '    사전 프로그램·도구는  bash bootstrap.sh  를 다시 실행하면 빠진 것만 설치합니다.\n' >&2
    exit 1
  fi
  info "정상 완료: 사전 프로그램, 도구, 스킬이 모두 정의한 대로 설치돼 있습니다"
else
  info "정의한 스킬이 전부 설치됐는지 확인: bash scripts/verify.sh   (한 번에 판정: bash scripts/status.sh --check)"
fi
