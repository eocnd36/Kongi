#!/bin/sh
# Codex를 Claude Code처럼: Codex 훅을 Kongi에 연결하고(세션·승인이 아일랜드에), 사용 한도를 위젯으로 보여 줍니다.
# Codex 훅 입력은 Claude Code와 같은 형식이라 Kongi의 훅 도우미가 그대로 받습니다.
set -u
CODEX="${CODEX_HOME:-$HOME/.codex}"
HOOKS="$CODEX/hooks.json"
CONFIG="$CODEX/config.toml"
# Claude Code 연결이 쓰는 고정 경로가 있으면 그것을 (Kongi를 옮겨도 Codex가 다시 묻지 않게)
HELPER="$HOME/Library/Application Support/ClaudeUsageBar/bin/claude-usage-hook"
[ -x "$HELPER" ] || HELPER="$KONGI"
COMMAND="\"$HELPER\" --agent codex"

if ! command -v jq >/dev/null 2>&1; then
  echo "This extension needs jq (built into macOS 15 and later)."
  exit 1
fi

# 화면에 보이는 글: Kongi가 넘겨주는 앱 언어(KONGI_LANGUAGE)로. 날짜·요일도 그 언어로 씁니다.
T_5H="Codex · 5 hours"; T_WEEK="Codex · weekly"; T_RESET="Reset"; T_RESETS="Resets %s"
T_SIGNIN="Sign in"; T_SIGNIN_DETAIL="Click to sign in with your ChatGPT account"
T_CONNECTED="Codex is connected"; T_TRUST="In Codex, approve Kongi's hooks once: in VS Code open Codex settings → Hooks, in the terminal run /hooks."; T_NOTICE="Codex needs one approval to show up in Kongi"; T_HOW="Click to see how"; T_REVIEW="Needs approval"; LOC=en_US.UTF-8
case "${KONGI_LANGUAGE:-en}" in
  ko*) T_5H="Codex · 5시간"; T_WEEK="Codex · 주간"; T_RESET="초기화됨"; T_RESETS="%s 초기화"
       T_SIGNIN="로그인"; T_SIGNIN_DETAIL="눌러서 ChatGPT 계정으로 로그인"
       T_CONNECTED="Codex 연결됨"; T_TRUST="Codex에서 Kongi 훅을 한 번 승인해 주세요: VS Code는 Codex 설정 → Hooks, 터미널은 /hooks."; T_NOTICE="Codex 작업을 Kongi에서 보려면 승인이 한 번 필요해요"; T_HOW="눌러서 방법 보기"; T_REVIEW="승인 필요"; LOC=ko_KR.UTF-8 ;;
  ja*) T_5H="Codex · 5時間"; T_WEEK="Codex · 週間"; T_RESET="リセット済み"; T_RESETS="%s にリセット"
       T_SIGNIN="サインイン"; T_SIGNIN_DETAIL="クリックしてChatGPTアカウントでサインイン"
       T_CONNECTED="Codexに接続しました"; T_TRUST="CodexでKongiのフックを一度承認してください：VS CodeはCodexの設定 → Hooks、ターミナルは /hooks。"; T_NOTICE="CodexをKongiに表示するには一度だけ承認が必要です"; T_HOW="クリックして方法を見る"; T_REVIEW="承認が必要"; LOC=ja_JP.UTF-8 ;;
  zh-Hant*) T_5H="Codex · 5 小時"; T_WEEK="Codex · 每週"; T_RESET="已重置"; T_RESETS="%s 重置"
       T_SIGNIN="登入"; T_SIGNIN_DETAIL="點一下以 ChatGPT 帳號登入"
       T_CONNECTED="已連線 Codex"; T_TRUST="請在 Codex 中核准一次 Kongi 的 hooks：VS Code 開啟 Codex 設定 → Hooks，終端機執行 /hooks。"; T_NOTICE="要在 Kongi 顯示 Codex，需要核准一次"; T_HOW="點一下查看方法"; T_REVIEW="需要核准"; LOC=zh_TW.UTF-8 ;;
  zh*) T_5H="Codex · 5 小时"; T_WEEK="Codex · 每周"; T_RESET="已重置"; T_RESETS="%s 重置"
       T_SIGNIN="登录"; T_SIGNIN_DETAIL="点按以使用 ChatGPT 账户登录"
       T_CONNECTED="已连接 Codex"; T_TRUST="请在 Codex 中批准一次 Kongi 的 hooks：VS Code 打开 Codex 设置 → Hooks，终端运行 /hooks。"; T_NOTICE="要在 Kongi 显示 Codex，需要批准一次"; T_HOW="点按查看方法"; T_REVIEW="需要批准"; LOC=zh_CN.UTF-8 ;;
  es*) T_5H="Codex · 5 horas"; T_WEEK="Codex · semanal"; T_RESET="Restablecido"; T_RESETS="Se restablece %s"
       T_SIGNIN="Iniciar sesión"; T_SIGNIN_DETAIL="Haz clic para iniciar sesión con tu cuenta de ChatGPT"
       T_CONNECTED="Codex está conectado"; T_TRUST="Aprueba una vez los hooks de Kongi en Codex: en VS Code, ajustes de Codex → Hooks; en la terminal, ejecuta /hooks."; T_NOTICE="Codex necesita una aprobación para aparecer en Kongi"; T_HOW="Haz clic para ver cómo"; T_REVIEW="Requiere aprobación"; LOC=es_ES.UTF-8 ;;
  fr*) T_5H="Codex · 5 heures"; T_WEEK="Codex · hebdomadaire"; T_RESET="Réinitialisé"; T_RESETS="Réinitialisation %s"
       T_SIGNIN="Se connecter"; T_SIGNIN_DETAIL="Cliquez pour vous connecter avec votre compte ChatGPT"
       T_CONNECTED="Codex est connecté"; T_TRUST="Approuvez une fois les hooks de Kongi dans Codex : dans VS Code, réglages de Codex → Hooks ; dans le terminal, lancez /hooks."; T_NOTICE="Codex doit être approuvé une fois pour apparaître dans Kongi"; T_HOW="Cliquez pour voir comment"; T_REVIEW="Approbation requise"; LOC=fr_FR.UTF-8 ;;
  de*) T_5H="Codex · 5 Stunden"; T_WEEK="Codex · wöchentlich"; T_RESET="Zurückgesetzt"; T_RESETS="Neu ab %s"
       T_SIGNIN="Anmelden"; T_SIGNIN_DETAIL="Klicken, um dich mit deinem ChatGPT-Konto anzumelden"
       T_CONNECTED="Codex ist verbunden"; T_TRUST="Gib Kongis Hooks in Codex einmal frei: in VS Code Codex-Einstellungen → Hooks, im Terminal /hooks ausführen."; T_NOTICE="Codex braucht einmal deine Freigabe, um in Kongi zu erscheinen"; T_HOW="Klicken, um zu sehen wie"; T_REVIEW="Freigabe nötig"; LOC=de_DE.UTF-8 ;;
  it*) T_5H="Codex · 5 ore"; T_WEEK="Codex · settimanale"; T_RESET="Ripristinato"; T_RESETS="Si ripristina %s"
       T_SIGNIN="Accedi"; T_SIGNIN_DETAIL="Fai clic per accedere con il tuo account ChatGPT"
       T_CONNECTED="Codex è connesso"; T_TRUST="Approva una volta gli hook di Kongi in Codex: in VS Code impostazioni di Codex → Hooks, nel terminale esegui /hooks."; T_NOTICE="Codex richiede un’approvazione per comparire in Kongi"; T_HOW="Fai clic per vedere come"; T_REVIEW="Serve approvazione"; LOC=it_IT.UTF-8 ;;
  pt*) T_5H="Codex · 5 horas"; T_WEEK="Codex · semanal"; T_RESET="Reiniciado"; T_RESETS="Reinicia %s"
       T_SIGNIN="Entrar"; T_SIGNIN_DETAIL="Clique para entrar com sua conta do ChatGPT"
       T_CONNECTED="O Codex está conectado"; T_TRUST="Aprove uma vez os hooks do Kongi no Codex: no VS Code, configurações do Codex → Hooks; no terminal, execute /hooks."; T_NOTICE="O Codex precisa de uma aprovação para aparecer no Kongi"; T_HOW="Clique para ver como"; T_REVIEW="Precisa de aprovação"; LOC=pt_BR.UTF-8 ;;
  ru*) T_5H="Codex · 5 часов"; T_WEEK="Codex · неделя"; T_RESET="Сброшено"; T_RESETS="Сброс %s"
       T_SIGNIN="Войти"; T_SIGNIN_DETAIL="Нажмите, чтобы войти через аккаунт ChatGPT"
       T_CONNECTED="Codex подключён"; T_TRUST="Один раз одобрите хуки Kongi в Codex: в VS Code — настройки Codex → Hooks, в терминале — команда /hooks."; T_NOTICE="Чтобы Codex появился в Kongi, нужно одно одобрение"; T_HOW="Нажмите, чтобы узнать как"; T_REVIEW="Нужно одобрение"; LOC=ru_RU.UTF-8 ;;
esac

# 승인 방법 안내 페이지 (앱 언어로). file:// 주소의 ?lang=은 열 때 빠질 수 있어 언어를 적은 복사본을 엽니다.
help_url() {
  sed "s/^<html>$/<html data-lang=\"${KONGI_LANGUAGE:-en}\">/" help.html > help.local.html 2>/dev/null
  printf 'file://%s/help.local.html' "$(pwd | sed 's/ /%20/g')"
}

# Codex가 Kongi 훅을 아직 승인하지 않았는지: hooks.json의 Kongi 훅마다 config.toml에 승인 기록이 있어야 합니다.
# 기록 이름은 "<hooks.json 경로>:<이벤트(snake_case)>:<묶음 번호>:<훅 번호>" (Codex가 쓰는 형식).
# shortcut: 승인 뒤에 훅 내용이 바뀌어 다시 승인이 필요한 경우(해시 불일치)는 알아보지 못합니다. Codex가 해시 방식을 공개하면 그것까지.
trust_keys() {
  jq -r --arg h "$HOOKS" '.hooks // {} | to_entries[] | .key as $e | .value | to_entries[] | .key as $g
    | .value.hooks // [] | to_entries[] | select(.value.command | tostring | contains("claude-usage-hook"))
    | "\($h):\($e | gsub("(?<a>[a-z])(?<b>[A-Z])"; "\(.a)_\(.b)") | ascii_downcase):\($g):\(.key)"' "$HOOKS" 2>/dev/null
}
needs_trust() {
  keys=$(trust_keys)
  [ -n "$keys" ] || return 1
  printf '%s\n' "$keys" | while IFS= read -r key; do
    grep -qsF "[hooks.state.\"$key\"]" "$CONFIG" || { echo missing; break; }
  done | grep -q missing
}

backup() { [ -f "$1" ] && cp "$1" "$1.kongi-backup"; }

connect() {
  mkdir -p "$CODEX"
  # 예전 버전(1.0)이 넣은 notify 한 줄은 훅이 대신하므로 뺍니다.
  if [ -f "$CONFIG" ] && grep -Eq '^notify = \[".*claude-usage-hook", "codex"\]$' "$CONFIG"; then
    backup "$CONFIG"
    tmp=$(mktemp)
    grep -Ev '^notify = \[".*claude-usage-hook", "codex"\]$' "$CONFIG" > "$tmp" && cat "$tmp" > "$CONFIG"
    rm -f "$tmp"
  fi
  # 이미 연결돼 있으면 (Codex 앱이 Claude Code 훅을 가져온 경우 포함) 그대로 둡니다.
  if grep -qsF "$HELPER" "$HOOKS" || grep -qs "claude-usage-hook" "$HOOKS" || grep -Eqs "^command = .*claude-usage-hook" "$CONFIG"; then
    echo "Codex hooks already reach Kongi."
    return
  fi
  backup "$HOOKS"
  [ -s "$HOOKS" ] || echo '{}' > "$HOOKS"
  tmp=$(mktemp)
  jq --arg cmd "$COMMAND" '
    def add(event; tools; seconds):
      .hooks[event] = ((.hooks[event] // []) + [
        ({hooks: [{type: "command", command: $cmd, timeout: seconds}]} + (if tools then {matcher: "*"} else {} end))
      ]);
    .hooks //= {}
    | add("SessionStart"; false; 10) | add("SessionEnd"; false; 3) | add("UserPromptSubmit"; false; 10)
    | add("PreToolUse"; true; 3600) | add("PostToolUse"; true; 10) | add("PermissionRequest"; true; 3600)
    | add("Stop"; false; 10)
  ' "$HOOKS" > "$tmp" && cat "$tmp" > "$HOOKS"
  rm -f "$tmp"
  echo "Added Kongi to $HOOKS"
  "$KONGI" notify "$T_CONNECTED" "$T_HOW" --symbol checkmark.circle.fill --seconds 12 --url "$(help_url)"
}

# 최근 Codex 대화들 중 가장 늦게 기록된 사용 한도 한 줄.
# 대화 여러 개가 함께 돌면 파일 수정 시각이 가장 늦은 대화의 한도가 가장 최신이 아닐 수 있어서, 기록 안의 timestamp로 고릅니다.
latest_limits() {
  find "$CODEX/sessions/" -name 'rollout-*.jsonl' -mtime -8 2>/dev/null \
    | while IFS= read -r file; do printf '%s\t%s\n' "$(stat -f %m "$file")" "$file"; done \
    | sort -rn | head -6 | cut -f2- \
    | while IFS= read -r file; do
        line=$(grep '"primary":{' "$file" | tail -1)
        [ -n "$line" ] && printf '%s\t%s\n' "$(printf '%s' "$line" | jq -r '.timestamp // ""')" "$line"
      done \
    | sort -r | head -1 | cut -f2-
}

# 위젯 하나: id 제목 한도(primary/secondary) 날짜형식 (요일·시각은 앱 언어로)
show_limit() {
  used=$(printf '%s' "$limits" | jq -r ".payload.rate_limits.$3.used_percent // empty")
  resets=$(printf '%s' "$limits" | jq -r ".payload.rate_limits.$3.resets_at // empty")
  if [ -z "$used" ]; then "$KONGI" widget "$1" --remove; return; fi
  now=$(date +%s)
  detail=""
  if [ -n "$resets" ]; then
    resets=${resets%.*}
    # shellcheck disable=SC2059
    if [ "$resets" -le "$now" ]; then used=0; detail="$T_RESET"; else detail=$(printf "$T_RESETS" "$(LC_ALL=$LOC date -r "$resets" "$4")"); fi
  fi
  used=${used%.*}
  "$KONGI" widget "$1" --title "$2" --value "$used%" --detail "$detail" --progress "$used%" \
    --symbol gauge.with.dots.needle.50percent --url "https://chatgpt.com/codex/settings/usage"
}

update() {
  if [ ! -f "$CODEX/auth.json" ]; then
    # Codex의 로그인 (ChatGPT 계정). 누르면 터미널에서 codex login을 실행합니다.
    printf '#!/bin/sh\nif command -v codex >/dev/null 2>&1; then codex login; else echo "Install Codex first."; open "https://developers.openai.com/codex"; fi\n' > login.command
    chmod +x login.command
    url="file://$(pwd | sed 's/ /%20/g')/login.command"
    "$KONGI" widget codex-login --title "Codex" --value "$T_SIGNIN" --detail "$T_SIGNIN_DETAIL" --symbol person.crop.circle.badge.plus --url "$url"
    return
  fi
  "$KONGI" widget codex-login --remove
  # Codex는 처음 보는 훅을 사용자가 승인해야 실행합니다. 승인 전이면 위젯으로 알리고,
  # Codex 작업이 막 시작됐으면(대화 기록이 2분 안에 바뀜) 아일랜드에도 알립니다 (6시간에 한 번만).
  if needs_trust; then
    url=$(help_url)
    "$KONGI" widget codex-trust --title "Codex" --value "$T_REVIEW" --detail "$T_HOW" --symbol exclamationmark.shield --url "$url"
    if [ -n "$(find "$CODEX/sessions/" -name 'rollout-*.jsonl' -mmin -2 2>/dev/null | head -1)" ] \
       && [ -z "$(find .trust-noticed -mmin -360 2>/dev/null)" ]; then
      "$KONGI" notify "$T_NOTICE" "$T_HOW" --symbol exclamationmark.shield --seconds 15 --url "$url" --id codex-trust
      touch .trust-noticed
    fi
  else
    "$KONGI" widget codex-trust --remove
  fi
  limits=$(latest_limits)
  [ -n "$limits" ] || return
  show_limit codex-5h "$T_5H" primary "+%H:%M"
  show_limit codex-week "$T_WEEK" secondary "+%a %H:%M"
}

connect
while :; do
  update
  [ -n "${KONGI_CODEX_ONCE:-}" ] && exit 0
  sleep 60
done
