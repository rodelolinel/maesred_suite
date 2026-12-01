#!/usr/bin/env bash
# =============================================================================
# Colores y estilos para terminal
# =============================================================================

readonly RESET='\033[0m'
readonly BOLD='\033[1m'
readonly RED='\033[0;31m'
readonly GREEN='\033[0;32m'
readonly YELLOW='\033[0;33m'
readonly BLUE='\033[0;34m'
readonly PURPLE='\033[0;35m'
readonly CYAN='\033[0;36m'
readonly GRAY='\033[0;90m'

colorize() {
    local color="$1"
    local text="$2"
    local prefix="${3:-}"
    local suffix="${4:-}"
    local code
    
    case "${color}" in
        red)    code="${RED}" ;;
        green)  code="${GREEN}" ;;
        yellow) code="${YELLOW}" ;;
        blue)   code="${BLUE}" ;;
        purple) code="${PURPLE}" ;;
        cyan)   code="${CYAN}" ;;
        gray)   code="${GRAY}" ;;
        *)      code="${RESET}" ;;
    esac
    
    echo -e "${prefix}${code}${text}${RESET}${suffix}"
}

info()    { echo -e "    ${BLUE}ℹ️  ${RESET}$*"; }
success() { echo -e "    ${GREEN}✅ ${RESET}$*"; }
warning() { echo -e "    ${YELLOW}⚠️  ${RESET}$*"; }
error()   { echo -e "    ${RED}❌ ${RESET}$*" >&2; }

section_header() {
    local title="$1"
    echo ""
    colorize "cyan" "    ━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━"
    colorize "cyan" "      ${title}"
    colorize "cyan" "    ━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━"
    echo ""
}