#!/usr/bin/env bash
# =============================================================================
# research-team.sh - 项目团队成员信息搜索 + 翻译工具
# 基于 Claude Code CLI (claude -p) 构建的两阶段 pipeline:
#   Stage 1: 用 Sonnet 联网搜索团队信息 → 输出结构化 JSON
#   Stage 2: 用 Haiku 批量翻译为目标语言
# =============================================================================
set -euo pipefail

# ── 颜色 ──
RED='\033[0;31m'; GREEN='\033[0;32m'; YELLOW='\033[1;33m'; CYAN='\033[0;36m'; NC='\033[0m'

# ── 默认参数 ──
RESEARCH_MODEL="sonnet"
TRANSLATE_MODEL="haiku"
OUTPUT_DIR="./output"
MAX_TURNS=15
MAX_BUDGET="1.00"

usage() {
  cat <<EOF
Usage: $(basename "$0") [OPTIONS] <project_name> <project_description>

搜索项目团队成员信息并翻译为目标语言

Arguments:
  project_name          项目名称 (例: "Saturn Credit")
  project_description   项目简介 (例: "yield-bearing stablecoin protocol")

Options:
  -l, --lang LANG       目标翻译语言 (默认: zh-CN 中文)
  -r, --research-model  搜索阶段模型 (默认: sonnet)
  -t, --translate-model 翻译阶段模型 (默认: haiku)
  -o, --output-dir DIR  输出目录 (默认: ./output)
  --max-turns N         最大搜索轮次 (默认: 15)
  --max-budget USD      最大预算 (默认: 1.00)
  --skip-translate      跳过翻译阶段
  -h, --help            显示帮助

Examples:
  $(basename "$0") "Saturn Credit" "yield-bearing stablecoin protocol backed by STRC"
  $(basename "$0") -l ja "Eigenlayer" "restaking protocol on Ethereum"
  $(basename "$0") -l en --research-model opus "Hyperliquid" "perpetual DEX"
EOF
  exit 0
}

# ── 解析参数 ──
LANG_TARGET="zh-CN"
SKIP_TRANSLATE=false

while [[ $# -gt 0 ]]; do
  case $1 in
    -l|--lang)           LANG_TARGET="$2"; shift 2 ;;
    -r|--research-model) RESEARCH_MODEL="$2"; shift 2 ;;
    -t|--translate-model) TRANSLATE_MODEL="$2"; shift 2 ;;
    -o|--output-dir)     OUTPUT_DIR="$2"; shift 2 ;;
    --max-turns)         MAX_TURNS="$2"; shift 2 ;;
    --max-budget)        MAX_BUDGET="$2"; shift 2 ;;
    --skip-translate)    SKIP_TRANSLATE=true; shift ;;
    -h|--help)           usage ;;
    -*)                  echo -e "${RED}Unknown option: $1${NC}"; usage ;;
    *)                   break ;;
  esac
done

if [[ $# -lt 2 ]]; then
  echo -e "${RED}Error: project_name and project_description are required${NC}"
  usage
fi

PROJECT_NAME="$1"
PROJECT_DESC="$2"

# ── 准备输出目录 ──
SAFE_NAME=$(echo "$PROJECT_NAME" | tr '[:upper:]' '[:lower:]' | tr ' ' '_' | tr -cd 'a-z0-9_-')
TIMESTAMP=$(date +%Y%m%d_%H%M%S)
mkdir -p "$OUTPUT_DIR"

RAW_JSON="$OUTPUT_DIR/${SAFE_NAME}_team_raw.json"
TRANSLATED_JSON="$OUTPUT_DIR/${SAFE_NAME}_team_${LANG_TARGET}.json"

# ── JSON Schema for structured output ──
read -r -d '' TEAM_SCHEMA << 'SCHEMA_EOF' || true
{
  "type": "object",
  "properties": {
    "project_name": { "type": "string", "description": "Official project name" },
    "project_description": { "type": "string", "description": "Brief project description" },
    "website": { "type": "string", "description": "Official website URL" },
    "twitter": { "type": "string", "description": "Official Twitter/X handle or URL" },
    "team_members": {
      "type": "array",
      "items": {
        "type": "object",
        "properties": {
          "name": { "type": "string", "description": "Full name" },
          "role": { "type": "string", "description": "Title/role at the project" },
          "education": { "type": "string", "description": "Education background" },
          "previous_experience": {
            "type": "array",
            "items": { "type": "string" },
            "description": "Previous work experience entries"
          },
          "expertise": {
            "type": "array",
            "items": { "type": "string" },
            "description": "Areas of expertise"
          },
          "linkedin_url": { "type": "string", "description": "LinkedIn profile URL" },
          "twitter_handle": { "type": "string", "description": "Twitter/X handle" },
          "other_links": {
            "type": "array",
            "items": { "type": "string" },
            "description": "Other relevant profile links"
          }
        },
        "required": ["name", "role"]
      }
    },
    "sources": {
      "type": "array",
      "items": { "type": "string" },
      "description": "URLs of sources used"
    }
  },
  "required": ["project_name", "team_members"]
}
SCHEMA_EOF

# =============================================================================
# Stage 1: Research — Web search for team member info
# =============================================================================
echo -e "${CYAN}━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━${NC}"
echo -e "${GREEN}[Stage 1] Researching team members for: ${YELLOW}${PROJECT_NAME}${NC}"
echo -e "${CYAN}  Model: ${RESEARCH_MODEL} | Max turns: ${MAX_TURNS} | Budget: \$${MAX_BUDGET}${NC}"
echo -e "${CYAN}━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━${NC}"

RESEARCH_PROMPT=$(cat <<PROMPT_EOF
You are a crypto/web3 project researcher. Your task is to find comprehensive team member information for the following project.

Project Name: ${PROJECT_NAME}
Project Description: ${PROJECT_DESC}

Instructions:
1. Use WebSearch to search for the project's team members, founders, and key executives.
2. Try multiple search queries: "[project name] team founders", "[project name] co-founder LinkedIn", site:rootdata.com, site:linkedin.com, etc.
3. For each team member found, gather:
   - Full name and role/title
   - Education background
   - Previous work experience (companies, roles)
   - Areas of expertise
   - LinkedIn URL and Twitter/X handle
4. Also find the project's official website and Twitter.
5. Include all source URLs you used.
6. Be thorough — search at least 3-5 different queries to get comprehensive results.
7. Output ONLY valid JSON matching the required schema. Do not include any explanation text.
PROMPT_EOF
)

# Run Stage 1
STAGE1_RAW=$(claude -p "$RESEARCH_PROMPT" \
  --model "$RESEARCH_MODEL" \
  --output-format json \
  --json-schema "$TEAM_SCHEMA" \
  --allowedTools WebSearch WebFetch \
  --max-turns "$MAX_TURNS" \
  --max-budget-usd "$MAX_BUDGET" \
  2>/dev/null) || true

# Extract structured_output (from --json-schema), fallback to .result
echo "$STAGE1_RAW" | jq -e '.structured_output // empty' > "$RAW_JSON" 2>/dev/null \
  || echo "$STAGE1_RAW" | jq -r '.result' > "$RAW_JSON" 2>/dev/null \
  || echo "$STAGE1_RAW" > "$RAW_JSON"

# If result is a string (not parsed JSON), try to parse it
if jq -e 'type == "string"' "$RAW_JSON" >/dev/null 2>&1; then
  jq -r '.' "$RAW_JSON" | jq '.' > "${RAW_JSON}.tmp" 2>/dev/null && mv "${RAW_JSON}.tmp" "$RAW_JSON" || true
fi

# Validate output
if ! jq -e '.team_members' "$RAW_JSON" >/dev/null 2>&1; then
  echo -e "${RED}[Error] Stage 1 did not produce valid team JSON.${NC}"
  echo -e "${YELLOW}Raw output saved to: ${RAW_JSON}${NC}"
  echo "$STAGE1_RAW" | jq '.' 2>/dev/null || echo "$STAGE1_RAW"
  exit 1
fi

MEMBER_COUNT=$(jq '.team_members | length' "$RAW_JSON")
echo ""
echo -e "${GREEN}[Stage 1 Complete] Found ${YELLOW}${MEMBER_COUNT}${GREEN} team members${NC}"
echo -e "  Raw JSON saved to: ${CYAN}${RAW_JSON}${NC}"
echo ""

# Preview
jq -r '.team_members[] | "  - \(.name) (\(.role))"' "$RAW_JSON"
echo ""

# =============================================================================
# Stage 2: Translate — Batch translate with Haiku
# =============================================================================
if [[ "$SKIP_TRANSLATE" == true ]]; then
  echo -e "${YELLOW}[Skipped] Translation stage${NC}"
  echo -e "${GREEN}Done! Output: ${CYAN}${RAW_JSON}${NC}"
  exit 0
fi

echo -e "${CYAN}━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━${NC}"
echo -e "${GREEN}[Stage 2] Translating to: ${YELLOW}${LANG_TARGET}${GREEN} with ${TRANSLATE_MODEL}${NC}"
echo -e "${CYAN}━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━${NC}"

RAW_CONTENT=$(cat "$RAW_JSON")

TRANSLATE_PROMPT=$(cat <<TRANSLATE_EOF
You are a professional translator. Translate the following JSON data to ${LANG_TARGET}.

Rules:
1. Translate ALL text values (descriptions, roles, education, experience, expertise) to ${LANG_TARGET}.
2. Do NOT translate: person names, company/project names, URLs, Twitter handles.
3. Keep the exact same JSON structure and keys (keys stay in English).
4. Keep all URLs and links unchanged.
5. Output ONLY the translated JSON, no explanation.

JSON to translate:
${RAW_CONTENT}
TRANSLATE_EOF
)

# Re-use the same schema for translated output
STAGE2_RAW=$(claude -p "$TRANSLATE_PROMPT" \
  --model "$TRANSLATE_MODEL" \
  --output-format json \
  --json-schema "$TEAM_SCHEMA" \
  --max-turns 3 \
  --max-budget-usd "0.20" \
  2>/dev/null) || true

# Extract structured_output, fallback to .result
echo "$STAGE2_RAW" | jq -e '.structured_output // empty' > "$TRANSLATED_JSON" 2>/dev/null \
  || echo "$STAGE2_RAW" | jq -r '.result' > "$TRANSLATED_JSON" 2>/dev/null \
  || echo "$STAGE2_RAW" > "$TRANSLATED_JSON"

# If result is a string, try to parse it
if jq -e 'type == "string"' "$TRANSLATED_JSON" >/dev/null 2>&1; then
  jq -r '.' "$TRANSLATED_JSON" | jq '.' > "${TRANSLATED_JSON}.tmp" 2>/dev/null && mv "${TRANSLATED_JSON}.tmp" "$TRANSLATED_JSON" || true
fi

if ! jq -e '.team_members' "$TRANSLATED_JSON" >/dev/null 2>&1; then
  echo -e "${RED}[Error] Translation did not produce valid JSON.${NC}"
  echo -e "${YELLOW}Raw (untranslated) output is still available at: ${RAW_JSON}${NC}"
  exit 1
fi

echo ""
echo -e "${GREEN}[Stage 2 Complete] Translation done${NC}"
echo -e "  Translated JSON saved to: ${CYAN}${TRANSLATED_JSON}${NC}"
echo ""

# =============================================================================
# Summary
# =============================================================================
echo -e "${CYAN}━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━${NC}"
echo -e "${GREEN}Done!${NC}"
echo -e "  Raw (English):  ${CYAN}${RAW_JSON}${NC}"
echo -e "  Translated:     ${CYAN}${TRANSLATED_JSON}${NC}"
echo -e "  Team members:   ${YELLOW}${MEMBER_COUNT}${NC}"
echo -e "${CYAN}━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━${NC}"

# Pretty-print preview of translated output
echo ""
echo -e "${YELLOW}Preview (translated):${NC}"
jq '.' "$TRANSLATED_JSON" | head -50
