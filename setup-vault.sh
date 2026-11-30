#!/bin/bash
# Script de preparação do ambiente de nuvem do Claude (claude.ai/code > ambiente > Setup script).
# Instala a sincronização do vault do Obsidian: a cada mensagem o Claude puxa o main do GitHub,
# e ao terminar cada resposta faz commit + push do que mudou. Gerado a partir de vault_sync.sh.
# Não precisa de variável nenhuma: usa o acesso ao GitHub que a sessão já tem (o repo do vault
# precisa estar ligado ao projeto/sessão). Opcional: VAULT_DIR para forçar a pasta do vault.
mkdir -p "$HOME/.claude-vault-sync" "$HOME/.claude"
cat > "$HOME/.claude-vault-sync/vault_sync.sh" <<'VAULT_SYNC_SH'
#!/bin/bash
# Sincroniza o vault do Obsidian (repo com "obsidian-vault" no remoto) com o GitHub nas sessões de nuvem.
# Chamado pelos hooks do ~/.claude/settings.json:
#   vault_sync.sh puxar   (SessionStart / UserPromptSubmit) -> traz o main do GitHub antes de o Claude responder
#   vault_sync.sh enviar  (Stop)                            -> commit + push do que mudou para o main
# Acha o vault sozinho; para forçar a pasta, defina VAULT_DIR. Desligar: CLAUDE_VAULT_SYNC_OFF=1.
# Nunca trava o Claude: erros vão para ~/.claude-vault-sync/erros.log e sai com 0.
ACAO="${1:-puxar}"
BASE="$HOME/.claude-vault-sync"
LOG="$BASE/erros.log"
mkdir -p "$BASE" 2>/dev/null
[ "$CLAUDE_VAULT_SYNC_OFF" = "1" ] && exit 0

log() { echo "$(date -u +%Y-%m-%dT%H:%M:%SZ) [$ACAO] $*" >> "$LOG" 2>/dev/null; }
g() { git -c core.quotepath=false -C "$DIR" "$@" 2>&1; }

RAW="$(cat 2>/dev/null)"
CWD="$(printf '%s' "$RAW" | sed -n 's/.*"cwd"[[:space:]]*:[[:space:]]*"\([^"]*\)".*/\1/p' | head -1)"

eh_vault() { git -C "$1" remote get-url origin 2>/dev/null | grep -q 'obsidian-vault'; }
DIR=""
for c in "$VAULT_DIR" "$CWD" "$CLAUDE_PROJECT_DIR" "$PWD" "$HOME"/* /home/user/* /workspace/* /workspaces/*; do
  [ -n "$c" ] && [ -d "$c" ] || continue
  top="$(git -C "$c" rev-parse --show-toplevel 2>/dev/null)" || continue
  if eh_vault "$top"; then DIR="$top"; break; fi
done
[ -z "$DIR" ] && exit 0

# uma sincronização por vez
exec 9>"$BASE/lock"
command -v flock >/dev/null 2>&1 && { flock -w 25 9 || { log "outra sincronização em andamento"; exit 0; }; }

# commits precisam de autor; usa o do ambiente se houver
git -C "$DIR" config user.email >/dev/null 2>&1 || ID=(-c user.name=Claude -c user.email=noreply@anthropic.com)

BR="$(git -C "$DIR" rev-parse --abbrev-ref HEAD 2>/dev/null)"

trazer_main() {   # junta o origin/main na branch atual sem stash; desfaz se der conflito
  if git -C "$DIR" merge-base --is-ancestor HEAD origin/main 2>/dev/null; then
    out="$(g merge --ff-only -q origin/main)" || { log "ff falhou: $out"; echo "$out"; return 1; }
  elif ! git -C "$DIR" merge-base --is-ancestor origin/main HEAD 2>/dev/null; then
    out="$(git "${ID[@]}" -C "$DIR" merge --no-edit -q origin/main 2>&1)" || { g merge --abort >/dev/null; log "merge falhou: $out"; echo "$out"; return 1; }
  fi
  return 0
}

case "$ACAO" in
  puxar)
    antes="$(g rev-parse HEAD)"
    out="$(g fetch -q origin main)" || { log "fetch falhou: $out"; exit 0; }
    if ! motivo="$(trazer_main)"; then
      echo "Aviso: não consegui atualizar o vault ($DIR) com o main do GitHub agora; a cópia local pode estar velha. Motivo do git: $(echo "$motivo" | tr -s '\n' ' ' | cut -c1-300)"
      exit 0
    fi
    g submodule update --init --recursive -q >/dev/null
    depois="$(g rev-parse HEAD)"
    if [ "$antes" != "$depois" ]; then
      n="$(g rev-list --count "$antes..$depois")"
      notas="$(g diff --name-only "$antes" "$depois" -- '*.md' | head -8 | paste -sd ';' -)"
      echo "Vault do Obsidian atualizado agora com $n commit(s) novo(s) do GitHub ($DIR). Notas mudadas: $notas"
    fi
    ;;
  enviar)
    T="$DIR/Turismo"
    if [ -e "$T/.git" ]; then
      if [ -n "$(git -C "$T" status --porcelain 2>/dev/null)" ]; then
        git -C "$T" add -A && git "${ID[@]}" -C "$T" commit -q -m "Turismo: sincronização automática $(TZ=America/Sao_Paulo date '+%Y-%m-%d %H:%M')" >/dev/null 2>&1
      fi
      git -C "$T" fetch -q origin main >/dev/null 2>&1
      if [ "$(git -C "$T" rev-list --count origin/main..HEAD 2>/dev/null)" != "0" ]; then
        if git -C "$T" rebase -q origin/main >/dev/null 2>&1; then
          out="$(git -C "$T" push -q origin HEAD:main 2>&1)" || log "Turismo: push falhou: $out"
        else git -C "$T" rebase --abort >/dev/null 2>&1; log "Turismo: rebase falhou"; fi
      fi
    fi
    if [ -n "$(g status --porcelain)" ]; then
      g add -A >/dev/null
      out="$(git "${ID[@]}" -C "$DIR" commit -q -m "vault (Claude, nuvem): sincronização automática $(TZ=America/Sao_Paulo date '+%Y-%m-%d %H:%M')" 2>&1)" || log "commit falhou: $out"
    fi
    g fetch -q origin main >/dev/null
    [ "$(g rev-list --count origin/main..HEAD)" = "0" ] && exit 0
    trazer_main >/dev/null || { log "conflito com o GitHub, não enviei"; exit 0; }
    if out="$(g push -q origin HEAD:main)"; then
      [ "$BR" != "main" ] && [ "$BR" != "HEAD" ] && g push -q origin "HEAD:$BR" >/dev/null
    else
      log "push para o main falhou: $out"
      [ "$BR" != "HEAD" ] && { out2="$(g push -q -u origin "HEAD:$BR")" || log "push da branch $BR falhou: $out2"; }
    fi
    ;;
esac
exit 0
VAULT_SYNC_SH
chmod +x "$HOME/.claude-vault-sync/vault_sync.sh"
python3 - <<'VAULT_SYNC_HOOKS'
import json, os
p = os.path.expanduser('~/.claude/settings.json')
try:
    s = json.load(open(p, encoding='utf-8'))
except Exception:
    s = {}
h = s.setdefault('hooks', {})
cmd = 'bash "$HOME/.claude-vault-sync/vault_sync.sh" '
for ev, arg, extra in [('SessionStart', 'puxar', {}), ('UserPromptSubmit', 'puxar', {}), ('Stop', 'enviar', {'async': True})]:
    lst = [g for g in h.get(ev, []) if not any('vault_sync' in x.get('command', '') for x in g.get('hooks', []))]
    lst.append({'hooks': [dict({'type': 'command', 'command': cmd + arg, 'timeout': 60}, **extra)]})
    h[ev] = lst
json.dump(s, open(p, 'w', encoding='utf-8'), indent=2, ensure_ascii=False)
VAULT_SYNC_HOOKS
echo "sincronização do vault instalada"
