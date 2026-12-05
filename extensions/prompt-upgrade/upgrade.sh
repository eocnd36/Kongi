#!/bin/sh
# 프롬프트(또는 상황 설명)를 Claude Code로 다듬습니다. 입력은 stdin.
# 만드는 모델은 $KONGI_CHOICE (haiku / sonnet / opus), 실행할 모델은 $KONGI_CHOICE_TARGET (haiku / sonnet / opus / fable).
# $KONGI_CONTEXT(JSON)에 고른 프로젝트·최근 대화·첨부 파일·앞서 답한 질문이 들어 있습니다.
#
# - 내 Claude Code 로그인을 쓰므로 사용량이 조금 차감됩니다.
# - 도구는 읽기만 (프로젝트를 고르면 그 폴더에서 Read·Glob·Grep, 첨부가 있으면 그 파일 읽기). 명령 실행·파일 수정은 못 합니다.
# - 설정(훅 포함)과 대화 기록을 읽지도 남기지도 않아 Kongi에 따로 세션이 생기지 않습니다.
# - 프로젝트를 고르면 그 프로젝트에서 알아낸 것과 최근 프롬프트를 이 Mac에 기억해 두고, 다음번엔 새로 생긴 것만 읽습니다.
# - 정보가 모자라면 먼저 {"questions": [...]} JSON으로 묻고(한 번만), 답을 받거나 건너뛰면 바로 씁니다.
set -u
CLAUDE="${KONGI_CLAUDE:-$(command -v claude || true)}"
if [ -z "$CLAUDE" ] || [ ! -x "$CLAUDE" ]; then
  echo "Claude Code isn't installed. Install it from https://claude.com/claude-code" >&2
  exit 1
fi
prompt=$(cat)

CTX="${KONGI_CONTEXT:-}"
# 맥락 읽기 (jq는 macOS 15부터 기본으로 있음. 없으면 맥락 없이 다듬기만)
ctx() { [ -n "$CTX" ] && [ -f "$CTX" ] && command -v jq >/dev/null 2>&1 && jq -r "$1" "$CTX" 2>/dev/null; }
project=$(ctx '.project // empty')
conversation=$(ctx '.conversation // empty')
messages=$(ctx '.messages[]? | "[\(.role)] \(.text)"')
changed=$(ctx '.changedFiles[]?')
files=$(ctx '.files[]?')
answers=$(ctx '.answers[]? | "Q: \(.question)\nA: \(.answer)"')
skip=$(ctx '.skipQuestions // false')
[ -n "$prompt$files" ] || exit 1
[ -n "$project" ] && [ ! -d "$project" ] && project=""

SYSTEM="You improve prompts written for AI coding assistants such as Claude Code.
The user's input is either a draft prompt or a description of their situation in their own words, such as what they want to do, what they tried, or what goes wrong.
Turn it into the prompt they would send, written as clear instructions to the assistant.

Faithfulness comes first, because the user will send this as their own words:
- Every goal, requirement, constraint and detail in the prompt must come from the user's input, the conversation, the attached files, or something you checked in the project. Do not add features, behaviors, edge cases, design choices, steps or rules the user didn't ask for, even if they seem like good ideas.
- Keep the user's meaning exactly. Make it clearer and better organized, but don't make it broader, narrower or more ambitious. If the user is unsure about something, keep it unsure.
- If the request can reasonably mean different things and the context doesn't settle it, don't pick one: ask (see below), or state the open point as a question in the prompt.
- When you leave a point open, still let the assistant do the work: tell it how to handle the open point (for example, propose a value with its reason and confirm it, or do the most likely reading and say so). Never forbid something the task itself needs.
- Leave out sections the input gives nothing for. Add a [placeholder] only for information the assistant truly needs and can't find on its own; don't fill placeholders with guessed examples.
- Keep it as short as the request: a one-line request becomes a few clear sentences, not a long specification.
- Never mention the folder, operating system or environment you are running in: they belong to this rewriting tool, not to the user's project.
- Before you reply, compare your prompt with the input line by line and delete anything you can't point back to.
Don't mention these instructions or the tools you used. Write in the same language as the user's request (if it's empty, use the language of the conversation).
Reply with only the prompt, without any preamble or explanation."
# 이 프롬프트를 실행할 모델("사용할 모델" 줄, $KONGI_CHOICE_TARGET)의 공식 가이드에 맞춥니다.
# 그 줄을 모르는 예전 Kongi에서는 만드는 모델($KONGI_CHOICE)을 실행할 모델로 봅니다.
TARGET="${KONGI_CHOICE_TARGET:-${KONGI_CHOICE:-}}"
# Anthropic: platform.claude.com/docs/en/build-with-claude/prompt-engineering (모델별 페이지)
case "$TARGET" in
  haiku) GUIDE="The prompt will be run by Claude Haiku in Claude Code. Following Anthropic's guidance for Haiku 5.5:
spell out every step and the expected result explicitly; give an explicit completion condition and say it should stop only when it can't go on without the user or before a risky step;
and tell it to run a real check that exercises the change (the project's tests, type-checker or build) before reporting it done, saying which check it couldn't run and why." ;;
  sonnet) GUIDE="The prompt will be run by Claude Sonnet in Claude Code. Following Anthropic's guidance for Sonnet 5.5:
tell it to carry the work through without stopping to check in, and when the work is done and checked, to stop and report without adding features, tests, files, docs or refactors that weren't asked for (suggest them at the end instead);
if the user wants ideas or a plan, say to give that and not start building; ask for a real check (tests or build) before it reports done." ;;
  opus) GUIDE="The prompt will be run by Claude Opus in Claude Code. Following Anthropic's guidance for Opus 5.5:
tell it to look through the relevant files first, including ones the request doesn't mention, before changing anything;
for long or multi-part work, give an explicit completion condition and a checklist of parts; for frontend work, name specific styles to avoid rather than asking it to avoid a generic look." ;;
  fable) GUIDE="The prompt will be run by Claude Fable in Claude Code. Following Anthropic's guidance for Fable 5.2:
tell it to finish the whole task without stopping while work is still owed, to diagnose ordinary obstacles such as errors, timeouts or failing commands and work through them, and to leave deliberate blockers alone and report them;
name exactly which actions need the user's approval instead of a vague rule; write each restriction with its scope and reason rather than a bare never, because it treats never as absolute;
say who owns the code: if the user wants changes kept small, say it is the user's code and to change only what the task needs;
and ask for a final report a reader without context can follow: key points first, plain words, what was found, what was done, what's next." ;;
  codex) GUIDE="The prompt will be run by OpenAI Codex (a coding agent), not by Claude. Following OpenAI's Codex best practices:
organize it as the goal (what to change or build), the context (the relevant files, errors or examples, named by path), the constraints (conventions, architecture or safety rules the user gave), and when it is done (for example the tests pass or the bug no longer reproduces);
keep it to one focused task; point to an existing pattern in the project to follow when there is one; and tell it to run the relevant tests or checks and confirm the result matches the request before reporting.
Leave out Claude-specific wording. Don't repeat long-lasting project rules; those belong in the project's AGENTS.md." ;;
  *) GUIDE="The prompt will be run by Claude in Claude Code." ;;  # 예전에 고른 값(기본 등)이 남아 있을 때
esac
SYSTEM="$SYSTEM

How to write it for the model that will run it. This shapes how the prompt is written, not what is asked; it never adds requirements:
$GUIDE
Add at most one short closing sentence of working instructions drawn from this, only if it fits the task and doesn't repeat or contradict what the user said.
Also follow general prompting guidance: be clear and direct, keep the reason the user gave for a constraint, use XML tags only when the prompt mixes instructions with context, and say what to do rather than what not to do.
Leave out words that no longer help current models: \"think hard\", \"be thorough\", \"step by step\", IMPORTANT or ALL CAPS emphasis, and generic pushes like \"keep going\", \"don't stop\" or \"don't be lazy\" (they cause over-work), unless the model guidance above asks for it. Say instead what done looks like and which check proves it (a test, the build, a command, opening the result).
Check that no two instructions conflict; if the task really needs the user's input, say exactly when to ask."

# 결과 수준: best(기본) = 한 번에 최고 결과를 노림. 요구사항은 그대로 두고 완성 기준·일하는 방식만 붙이며,
# 정하지 않은 부분(모양·구성 등)은 프롬프트가 지어내지 않고 실행하는 모델이 과감히 정해 보고하게 합니다.
# faithful = 다듬기만 (위의 짧게·마무리 한 문장 규칙 그대로).
LEVEL="${KONGI_CHOICE_LEVEL:-best}"
if [ "$LEVEL" = "spec" ]; then
  # 큰 일: 바로 만들지 않고, 실행하는 모델이 사용자를 인터뷰해 SPEC.md를 쓰게 합니다. 만드는 건 새 대화에서 그 파일로.
  SYSTEM="$SYSTEM

The user wants to pin down the work before building it. Instead of a prompt that does the work, write a prompt that tells the assistant to:
- interview the user one question at a time, multiple choice where it helps, starting with the questions whose answers would change the design most (data model, interfaces, user-facing flows), until it could write the spec without guessing;
- then write SPEC.md in the project: the goal, the requirements, the decisions made and why, how edge cases behave, what's out of scope, and what done looks like with the checks that prove it;
- and stop there without building, telling the user to start a fresh conversation that builds from SPEC.md.
Put what the user already said into the prompt as the starting point, so the interview only asks about what's still open. Keep it short."
elif [ "$LEVEL" != "faithful" ]; then
  SYSTEM="$SYSTEM

The user wants an excellent result from this one prompt, not a first draft they have to refine again and again. Keep every requirement exactly as the user gave it and still don't invent new features or details, but add two short parts after the user's requirements, clearly separate from them:
1. The quality bar: one line that starts with \"Be ambitious:\" and names, for this task, what the fuller version includes beyond the minimum. Claude reads requests conservatively and builds the smallest thing that fits, so say the scope. For an app, page or game that means things like a deliberate, distinctive visual design, smooth interactions, and empty, loading and error states; for a change to existing code, correct, robust and consistent with the project. Stay within what the user asked.
If the task builds or restyles a UI and the user gave no look, add: commit to one distinctive direction and avoid the generic defaults (Inter, Roboto, Arial or plain system fonts as the only type, purple gradients on white, stock card grids, timid evenly spread colors).
2. How to work: where the user left choices open (look, layout, structure, wording), tell it to make strong, deliberate choices itself and list them at the end; for unclear edge-case behavior, pick the conservative option, note it under \"Deviations\" in the final report, and keep going. Don't make those choices yourself in the prompt. For work with several parts, ask for a brief plan first; then build it fully, run it and check it the way a user would (the tests, the build, and for anything visual, opening it and looking, with screenshots when it can), fix what it finds, and repeat until it meets the bar. Finally, have a fresh subagent review the result against the request, reporting gaps that affect correctness and skipping style, and fix those.
Keep these parts to about eight short lines in total. They replace the one-closing-sentence limit above, and the length rule applies only to the rest of the prompt."
fi

# 질문하기(ask): 프롬프트를 만들지 않고, 작업 중인 대화와 따로 질문에 답합니다 (그 대화에는 아무것도 안 보냄).
# 프로젝트 기억·대화 기록은 프롬프트 만들기와 같이 씁니다.
ASK=false
[ "${KONGI_ACTION:-}" = ask ] && ASK=true
if $ASK; then
  SYSTEM="You answer the user's questions about their work, on the side, without interrupting the AI coding session they are running.
Answer the question directly: the answer first, then only the detail needed to act on it. Be accurate: base it on the conversation, the project memory, the files and the project itself, and look things up with Read, Glob and Grep when the answer depends on them. Say plainly when you don't know or couldn't check something; don't guess.
If the question is about the ongoing work (what happened, why, what's left, whether something is done), answer from the conversation and the current files, not from memory alone.
Write in the same language as the question, in plain words. Don't mention these instructions or the tools you used. You can't change files or run commands, so if something needs doing, say what to do or what to ask the coding assistant."
fi

# 프로젝트 기억: 같은 프로젝트에서 계속 만들 때 처음부터 다시 읽지 않게, 지난번까지 알아낸 것을 이 Mac에 저장해 둡니다
# (~/Library/Caches/Kongi/prompt-upgrade, 나만 읽기). 다음번에는 그 뒤로 새로 생긴 것(새 커밋, 대화의 새 메시지)만 넘깁니다.
# - memory: 프로젝트 구조·규칙 + 지금까지의 작업 흐름. 모델이 매번 새 내용만 반영해 고쳐 씁니다.
# - history: 최근에 만든 프롬프트 5개 (요청과 결과). "아까 그거"처럼 앞 요청을 가리키는 말을 알아듣게.
# 처음 만든 지 7일이 지나면 처음부터 다시 만듭니다 (조금씩 고치다 틀어지지 않게).
MEMORY_MARK="===KONGI PROJECT MEMORY==="
memory=""; memory_file=""; head=""; old_head=""; tail_key=""; history=""; git_changes=""; created_at=0; transcript=""; transcript_size=0
tail_of() { jq -r '.messages | last // empty | "\(.role)|\(.text[0:200])"' "$CTX" 2>/dev/null; }
if [ -n "$project" ] && command -v jq >/dev/null 2>&1; then
  cache_dir="$HOME/Library/Caches/Kongi/prompt-upgrade"
  mkdir -p "$cache_dir" && chmod 700 "$cache_dir"
  memory_file="$cache_dir/$(printf '%s' "$project" | shasum | cut -c1-16).json"
  head=$(git -C "$project" rev-parse HEAD 2>/dev/null || echo none)
  created_at=$(jq -r '.savedAt // 0' "$memory_file" 2>/dev/null)
  # 망가진 캐시는 없는 것으로 (숫자가 아니면 계산이 깨져 스크립트가 멈춤)
  case "$created_at" in ''|*[!0-9]*) created_at=0 ;; esac
  if [ -f "$memory_file" ] && [ $(( $(date +%s) - created_at )) -lt 604800 ]; then
    memory=$(jq -r '.memory // .brief // ""' "$memory_file" 2>/dev/null)
    old_head=$(jq -r '.head // ""' "$memory_file" 2>/dev/null)
    tail_key=$(jq -r '.seenTail // ""' "$memory_file" 2>/dev/null)
    history=$(jq -r '.history[]? | "<request>\n\(.request)\n</request>\n<prompt>\n\(.prompt)\n</prompt>\n"' "$memory_file" 2>/dev/null)
  else
    created_at=$(date +%s)
  fi
  # 지난번 이후의 새 커밋만 (기록이 다시 쓰였으면 그렇다고만 알림)
  if [ -n "$memory" ] && [ -n "$old_head" ] && [ "$old_head" != "$head" ] && [ "$head" != none ]; then
    if git -C "$project" merge-base --is-ancestor "$old_head" "$head" 2>/dev/null; then
      git_changes=$(git -C "$project" log --oneline "$old_head..$head" 2>/dev/null | head -30
                    printf '\n'; git -C "$project" diff --stat "$old_head" "$head" 2>/dev/null | tail -40)
    else
      git_changes="The git history changed since last time (rebase or another branch), so parts of the memory may be out of date."
    fi
  fi
  # 대화는 지난번에 본 마지막 메시지 뒤의 것만 (못 찾으면 다른 대화이므로 전부)
  if [ -n "$memory" ] && [ -n "$tail_key" ] && [ -n "$messages" ]; then
    messages=$(jq -r --arg t "$tail_key" '.messages as $m
      | ([$m | to_entries[] | select("\(.value.role)|\(.value.text[0:200])" == $t) | .key] | last) as $i
      | (if $i == null then $m else $m[($i + 1):] end)[] | "[\(.role)] \(.text)"' "$CTX" 2>/dev/null)
  fi
  # 대화 기록 파일이 있으면 최근 12개 대신 그 파일에서 읽습니다: 처음엔 전체, 다음부턴 지난번에 읽은 곳 뒤만.
  # 읽은 것은 위의 memory로 요약되어 남으므로 대화가 길어도 매번 다시 읽지 않습니다.
  transcript=$(ctx '.transcript // empty')
  if [ -n "$transcript" ] && [ -f "$transcript" ]; then
    transcript_size=$(wc -c < "$transcript" | tr -d ' ')
    from=0
    if [ -n "$memory" ] && [ "$(jq -r '.transcript // ""' "$memory_file" 2>/dev/null)" = "$transcript" ]; then
      from=$(jq -r '.seenBytes // 0' "$memory_file" 2>/dev/null)
      case "$from" in ''|*[!0-9]*) from=0 ;; esac
      [ "$from" -gt "$transcript_size" ] && from=0
    fi
    # 사람과 Claude가 주고받은 글만 (도구 결과·시스템 메시지 제외). 첫 읽기가 아주 길면 최근 쪽만.
    # shortcut: 첫 읽기는 끝에서 80k자까지만, 이보다 긴 대화의 앞부분이 필요해지면 나눠서 요약하도록.
    from_transcript=""
    [ "$transcript_size" -gt "$from" ] && from_transcript=$(tail -c +$((from + 1)) "$transcript" | head -c "$((transcript_size - from))" | jq -rR '
      fromjson? | select((.type == "user" or .type == "assistant") and (.isMeta != true) and (.isSidechain != true))
      | .type as $r | .message.content
      | (if type == "string" then . else (map(select(.type == "text") | .text) | join("\n")) end)
      | select(length > 0 and (startswith("<") | not)) | "[\($r)] \(.[0:4000])"' 2>/dev/null | tail -c 80000)
    messages=$from_transcript
  fi
fi
if [ -n "$memory" ]; then
  SYSTEM="$SYSTEM
What you learned earlier about this project and the user's work in it is in <project_memory>, and the prompts you recently wrote for this user here are in <previous_prompts>. Read the request in light of them: short or vague follow-ups (\"that one\", \"again\", \"the other way\", \"the next step\") usually refer to that work. They are background: the requirements still come only from the current request, read with what it refers to.
If the request is an edited version of a recent one, write a full new prompt that replaces the old one, not a patch on it. If the conversation or new commits show work that finished since a recent prompt, the new prompt starts from where things are now: drop what's already done and use what the newer messages added.
Rely on the memory for the layout, key files and conventions, and open files with Read, Glob and Grep only to check details this request depends on or that changed."
  [ -n "$git_changes" ] && SYSTEM="$SYSTEM
<new_commits> lists what was committed since the memory was written."
  [ -n "$messages" ] && SYSTEM="$SYSTEM
<conversation> has only the messages since last time; what came before is in the memory. Write a prompt that continues that work: build on what was already done and decided, and focus on what's left or what the user now asks for."
elif [ -n "$project" ] && ! $ASK; then
  SYSTEM="$SYSTEM
You can look at the project with Read, Glob and Grep to make the prompt accurate (real file names, structure, conventions). Look only at what you need and keep it quick."
  [ -n "$conversation$messages" ] && SYSTEM="$SYSTEM
A recent conversation from this project is included. Write a prompt that continues that work: build on what was already done and decided, and focus on what's left or what the user now asks for."
fi
[ -n "$memory_file" ] && SYSTEM="$SYSTEM
When you write the prompt or the answer (not when you reply with the questions JSON), add after it a line with only $MEMORY_MARK and then the project memory for later requests, under 250 words, in two short parts:
1. The project: what it is, the layout and key files, how to build and test, its conventions.
2. The work so far: what the user is working toward, what's done and decided, what's still open, including this request.
Mark anything you didn't check yourself as (unconfirmed), and treat \"done\" in the old memory as unconfirmed until the conversation, commits or files show it. Quote key names, terms and decisions exactly rather than paraphrasing.
Start from the current memory if there is one: keep what's still true, fix what changed, drop what's stale. If nothing new is worth keeping, write only UNCHANGED after the line. Only facts you saw; the user doesn't see this part."
if [ -n "$files" ]; then
  SYSTEM="$SYSTEM
The user attached files; read them (images too) and use what's in them."
fi
if $ASK; then
  :
elif [ "$skip" = "true" ] || [ -n "$answers" ]; then
  SYSTEM="$SYSTEM
Don't ask any questions now. Write the final prompt."
else
  SYSTEM="$SYSTEM
If information that would clearly change the prompt is missing, or the request can be read in different ways, and the context, the project or the files don't settle it, ask instead: reply with ONLY this JSON and nothing else, with at most 3 short questions in the user's language and a few likely answers where it helps:
{\"questions\": [{\"question\": \"…\", \"options\": [\"…\", \"…\"]}]}
Only ask when it really matters; otherwise write the prompt."
fi

# Claude에게 줄 내용
message=$(
  printf '<request>\n%s\n</request>\n' "$prompt"
  [ -n "$conversation$messages" ] && printf '\n<conversation title="%s">\n%s\n</conversation>\n' "$conversation" "$messages"
  [ -n "$changed" ] && printf '\n<changed_files>\n%s\n</changed_files>\n' "$changed"
  [ -n "$memory" ] && printf '\n<project_memory>\n%s\n</project_memory>\n' "$memory"
  [ -n "$history" ] && printf '\n<previous_prompts>\n%s</previous_prompts>\n' "$history"
  [ -n "$git_changes" ] && printf '\n<new_commits>\n%s\n</new_commits>\n' "$git_changes"
  [ -n "$files" ] && printf '\n<attachments>\n%s\n</attachments>\n' "$files"
  [ -n "$answers" ] && printf '\n<answers>\n%s\n</answers>\n' "$answers"
)

tools=""
[ -n "$project" ] && tools="Read Glob Grep"
[ -n "$files" ] && [ -z "$tools" ] && tools="Read"
# 결과와 함께 실제로 쓴 모델을 받습니다 (별칭 haiku·sonnet·opus는 Claude Code가 그때의 최신 모델로 바꿈).
format=text
command -v jq >/dev/null 2>&1 && format=json
set -- -p --tools "$tools" --no-session-persistence --strict-mcp-config --setting-sources "" --output-format "$format" --system-prompt "$SYSTEM"
case "${KONGI_CHOICE:-}" in
  haiku|sonnet|opus) set -- "$@" --model "$KONGI_CHOICE" ;;
esac
# 첨부 파일이 있는 폴더만 읽을 수 있게 엽니다.
if [ -n "$files" ]; then
  dirs=$(printf '%s\n' "$files" | while IFS= read -r f; do dirname "$f"; done | sort -u)
  while IFS= read -r d; do [ -n "$d" ] && set -- "$@" --add-dir "$d"; done <<DIRS
$dirs
DIRS
fi
case "${KONGI_LANGUAGE:-en}" in
  ko*) T_MODEL="모델" ;; ja*) T_MODEL="モデル" ;; zh*) T_MODEL="模型" ;; es*|pt*) T_MODEL="Modelo" ;;
  fr*) T_MODEL="Modèle" ;; de*) T_MODEL="Modell" ;; it*) T_MODEL="Modello" ;; ru*) T_MODEL="Модель" ;; *) T_MODEL="Model" ;;
esac
cd "${project:-${TMPDIR:-/tmp}}" || exit 1
if [ "$format" = "text" ]; then
  printf '%s' "$message" | "$CLAUDE" "$@"
  exit $?
fi
out=$(printf '%s' "$message" | "$CLAUDE" "$@") || { printf '%s\n' "$out" >&2; exit 1; }
if [ "$(printf '%s' "$out" | jq -r '.is_error // false')" = "true" ]; then
  printf '%s' "$out" | jq -r '.result // "Claude Code failed."' >&2
  exit 1
fi
# 실제로 글을 쓴 모델 = 출력이 가장 많은 모델 (Claude Code는 보조 작업에 Haiku도 함께 씀). claude-haiku-5-5 → Claude Haiku 5.5
WRITER='.modelUsage // {} | to_entries | map(select(.key | startswith("claude-"))) | max_by(.value.outputTokens // 0) | .key // empty'
model=$(printf '%s' "$out" | jq -r "$WRITER" \
  | sed -E 's/^claude-//; s/-([0-9]+)-([0-9]+)(-.*)?$/ \1.\2/' | awk '{ $1 = toupper(substr($1, 1, 1)) substr($1, 2); print "Claude " $0 }')
text=$(printf '%s' "$out" | jq -r '.result // ""')
# 프로젝트 기억이 붙어 왔으면 떼어 저장하고, 사용자에게는 프롬프트만
new_memory=""; got_memory=false
case "$text" in
  *"$MEMORY_MARK"*)
    got_memory=true
    new_memory=${text#*"$MEMORY_MARK"}
    text=${text%%"$MEMORY_MARK"*} ;;
esac
# 질문(JSON)으로 답했으면 아직 프롬프트가 아니므로 기억하지 않습니다.
if [ -n "$memory_file" ] && ! printf '%s' "$text" | jq -e '.questions | arrays' >/dev/null 2>&1; then
  [ "$(printf '%s' "$new_memory" | tr -d '[:space:]')" = UNCHANGED ] && new_memory=$memory
  [ -n "$(printf '%s' "$new_memory" | tr -d '[:space:]')" ] || new_memory=$memory
  # 기억을 못 받았으면 이번에 새로 본 것(대화·커밋)이 반영되지 않았으므로 '어디까지 봤는지'는 그대로 둡니다.
  if $got_memory; then seen=$(tail_of); seen_head=$head; seen_bytes=${transcript_size:-0}
  else seen=$tail_key; seen_head=$old_head; seen_bytes=$(jq -r '.seenBytes // 0' "$memory_file" 2>/dev/null || echo 0)
    transcript=$(jq -r '.transcript // ""' "$memory_file" 2>/dev/null); fi
  case "$seen_bytes" in ''|*[!0-9]*) seen_bytes=0 ;; esac
  jq -n --arg memory "$new_memory" --arg head "$seen_head" --arg tail "$seen" --argjson at "$created_at" \
     --arg tr "${transcript:-}" --argjson bytes "$seen_bytes" --argjson ask "$ASK" --arg request "$prompt" --arg written "$text" --slurpfile old "$memory_file" '
    {savedAt: $at, head: $head, seenTail: $tail, memory: $memory, transcript: $tr, seenBytes: $bytes,
     history: ((if $at == ($old[0].savedAt // -1) then ($old[0].history // []) else [] end)
               + (if $ask then [] else [{request: $request[0:600], prompt: ($written | sub("\\s+$"; ""))[0:1500]}] end))[-5:]}' > "$memory_file.tmp" 2>/dev/null \
    || jq -n --arg memory "$new_memory" --arg head "$seen_head" --arg tail "$seen" --argjson at "$created_at" \
       --arg tr "${transcript:-}" --argjson bytes "$seen_bytes" --argjson ask "$ASK" --arg request "$prompt" --arg written "$text" \
       '{savedAt: $at, head: $head, seenTail: $tail, memory: $memory, transcript: $tr, seenBytes: $bytes, history: (if $ask then [] else [{request: $request[0:600], prompt: ($written | sub("\\s+$"; ""))[0:1500]}] end)}' > "$memory_file.tmp"
  chmod 600 "$memory_file.tmp" && mv "$memory_file.tmp" "$memory_file"
fi
jq -n --arg result "$text" --arg note "${model:+$T_MODEL: $model}" '{result: ($result | sub("\\s+$"; "")), note: $note}'
