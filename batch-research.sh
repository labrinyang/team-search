#!/usr/bin/env bash
# =============================================================================
# batch-research.sh - 批量搜索多个项目的团队信息
# 从 CSV/JSON 输入文件读取项目列表, 逐个调用 research-team.sh
# =============================================================================
set -euo pipefail

RED='\033[0;31m'; GREEN='\033[0;32m'; YELLOW='\033[1;33m'; CYAN='\033[0;36m'; NC='\033[0m'
SCRIPT_DIR="$(cd "$(dirname "$0")" && pwd)"

usage() {
  cat <<EOF
Usage: $(basename "$0") [OPTIONS] <input_file>

从输入文件批量搜索多个项目的团队成员信息

Input file format (JSON):
  [
    { "name": "Saturn Credit", "description": "yield-bearing stablecoin protocol" },
    { "name": "Eigenlayer", "description": "restaking protocol on Ethereum" }
  ]

Input file format (CSV - first line is header):
  name,description
  Saturn Credit,yield-bearing stablecoin protocol
  Eigenlayer,restaking protocol on Ethereum

Options:
  -l, --lang LANG       目标翻译语言 (默认: zh-CN)
  -o, --output-dir DIR  输出目录 (默认: ./output)
  --skip-translate      跳过翻译阶段
  --parallel N          并行数量 (默认: 1, 串行执行)
  -h, --help            显示帮助

Examples:
  $(basename "$0") projects.json
  $(basename "$0") -l ja projects.csv
  $(basename "$0") --parallel 2 projects.json
EOF
  exit 0
}

LANG_TARGET="zh-CN"
OUTPUT_DIR="./output"
SKIP_TRANSLATE=""
PARALLEL=1

while [[ $# -gt 0 ]]; do
  case $1 in
    -l|--lang)        LANG_TARGET="$2"; shift 2 ;;
    -o|--output-dir)  OUTPUT_DIR="$2"; shift 2 ;;
    --skip-translate) SKIP_TRANSLATE="--skip-translate"; shift ;;
    --parallel)       PARALLEL="$2"; shift 2 ;;
    -h|--help)        usage ;;
    -*)               echo -e "${RED}Unknown option: $1${NC}"; usage ;;
    *)                break ;;
  esac
done

if [[ $# -lt 1 ]]; then
  echo -e "${RED}Error: input file is required${NC}"
  usage
fi

INPUT_FILE="$1"

if [[ ! -f "$INPUT_FILE" ]]; then
  echo -e "${RED}Error: file not found: $INPUT_FILE${NC}"
  exit 1
fi

mkdir -p "$OUTPUT_DIR"

# ── Parse input file ──
PROJECTS_JSON=""
case "$INPUT_FILE" in
  *.json)
    PROJECTS_JSON=$(cat "$INPUT_FILE")
    ;;
  *.csv)
    # Convert CSV to JSON (skip header line)
    PROJECTS_JSON=$(tail -n +2 "$INPUT_FILE" | awk -F',' '{
      gsub(/^[ \t]+|[ \t]+$/, "", $1);
      gsub(/^[ \t]+|[ \t]+$/, "", $2);
      printf "{\"name\":\"%s\",\"description\":\"%s\"}\n", $1, $2
    }' | jq -s '.')
    ;;
  *)
    echo -e "${RED}Error: unsupported file format. Use .json or .csv${NC}"
    exit 1
    ;;
esac

TOTAL=$(echo "$PROJECTS_JSON" | jq 'length')
echo -e "${CYAN}━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━${NC}"
echo -e "${GREEN}Batch Research: ${YELLOW}${TOTAL}${GREEN} projects | Lang: ${YELLOW}${LANG_TARGET}${NC}"
echo -e "${CYAN}━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━${NC}"

SUCCESS=0
FAIL=0
RESULTS=()

run_one() {
  local idx="$1"
  local name desc
  name=$(echo "$PROJECTS_JSON" | jq -r ".[$idx].name")
  desc=$(echo "$PROJECTS_JSON" | jq -r ".[$idx].description")

  echo ""
  echo -e "${CYAN}[$(( idx + 1 ))/${TOTAL}] ${YELLOW}${name}${NC}"

  if "$SCRIPT_DIR/research-team.sh" \
    -l "$LANG_TARGET" \
    -o "$OUTPUT_DIR" \
    $SKIP_TRANSLATE \
    "$name" "$desc"; then
    echo -e "${GREEN}  [OK] ${name}${NC}"
    return 0
  else
    echo -e "${RED}  [FAIL] ${name}${NC}"
    return 1
  fi
}

if [[ "$PARALLEL" -le 1 ]]; then
  # Sequential execution
  for (( i=0; i<TOTAL; i++ )); do
    if run_one "$i"; then
      SUCCESS=$((SUCCESS + 1))
    else
      FAIL=$((FAIL + 1))
    fi
  done
else
  # Parallel execution with xargs
  for (( i=0; i<TOTAL; i++ )); do
    echo "$i"
  done | xargs -P "$PARALLEL" -I {} bash -c "$(declare -f run_one); PROJECTS_JSON='$PROJECTS_JSON' SCRIPT_DIR='$SCRIPT_DIR' LANG_TARGET='$LANG_TARGET' OUTPUT_DIR='$OUTPUT_DIR' SKIP_TRANSLATE='$SKIP_TRANSLATE' TOTAL='$TOTAL' run_one {}"
  # Note: success/fail counts won't be accurate in parallel mode
  SUCCESS=$TOTAL
fi

# ── Merge all results into a single file ──
MERGED="$OUTPUT_DIR/all_teams_${LANG_TARGET}.json"
find "$OUTPUT_DIR" -name "*_team_${LANG_TARGET}.json" -type f | sort | while read -r f; do
  cat "$f"
done | jq -s '.' > "$MERGED" 2>/dev/null || true

echo ""
echo -e "${CYAN}━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━${NC}"
echo -e "${GREEN}Batch Complete!${NC}"
echo -e "  Total:   ${YELLOW}${TOTAL}${NC}"
echo -e "  Success: ${GREEN}${SUCCESS}${NC}"
echo -e "  Failed:  ${RED}${FAIL}${NC}"
echo -e "  Merged:  ${CYAN}${MERGED}${NC}"
echo -e "${CYAN}━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━${NC}"
