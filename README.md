# claude-avisos

Scripts para as sessões do Claude Code na nuvem (claude.ai/code). Sem token nem dados pessoais neste repositório.

## Avisos no Telegram

```bash
curl -fsSL https://raw.githubusercontent.com/Falg262/claude-avisos/main/setup-nuvem.sh | bash
```

Variáveis do ambiente: `CLAUDE_NOTIFY_TG_TOKEN` e `CLAUDE_NOTIFY_TG_CHAT`. Rede: liberar `api.telegram.org`.
Opcional: `CLAUDE_NOTIFY_SO_PROJETOS` (JSON `{"chan_...": "Nome"}`) faz o bot avisar só desses projetos do app; sessões de outros projetos ou fora de projeto não avisam.

## Sincronizar o vault do Obsidian

```bash
curl -fsSL https://raw.githubusercontent.com/Falg262/claude-avisos/main/setup-vault.sh | bash
```

A cada mensagem o Claude traz o `main` do vault do GitHub; ao fim de cada resposta faz commit e push para o `main`.
Acha sozinho o repositório cujo remoto tem `obsidian-vault` (ou use `VAULT_DIR`). Desligar: `CLAUDE_VAULT_SYNC_OFF=1`.
Erros ficam em `~/.claude-vault-sync/erros.log`.
