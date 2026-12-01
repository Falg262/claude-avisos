#!/bin/bash
# Script de preparação do ambiente de nuvem do Claude (claude.ai/code > ambiente > Setup script).
# Instala os avisos do Claude no Telegram em toda sessão de nuvem. Gerado a partir de claude_notify.py.
# Precisa, nas variáveis do ambiente: CLAUDE_NOTIFY_TG_TOKEN e CLAUDE_NOTIFY_TG_CHAT.
# Opcional: CLAUDE_NOTIFY_PROJETOS = JSON com {"id do projeto": "nome"} para mostrar o nome do projeto.
# E na rede do ambiente: liberar api.telegram.org.
mkdir -p "$HOME/.claude-notify" "$HOME/.claude"
cat > "$HOME/.claude-notify/claude_notify.py" <<'CLAUDE_NOTIFY_PY'
#!/usr/bin/env python3
# Avisos do Claude no Telegram, versão nuvem (Linux). Mesma ideia do claude-notify.ps1 do LemoX.
# Chamado pelos hooks do ~/.claude/settings.json: claude_notify.py inicio|precisa|fim|encerrar|painel
# Token e chat id vêm das variáveis do ambiente: CLAUDE_NOTIFY_TG_TOKEN e CLAUDE_NOTIFY_TG_CHAT.
# Nunca falha: qualquer erro vai para ~/.claude-notify/erros.log e sai com 0.
import json, os, re, sys, time, urllib.request
from datetime import datetime, timedelta, timezone

FUSO = timezone(timedelta(hours=-3))  # America/Fortaleza (sem horário de verão)
ONDE = '☁️ nuvem'
LINK_APP = os.environ.get('CLAUDE_NOTIFY_LINK', 'https://claude.ai/code')
BASE = os.path.expanduser('~/.claude-notify')


def agora():
    return datetime.now(FUSO)


def tg(token, chat, metodo, corpo):
    corpo = dict(corpo, chat_id=str(chat))
    req = urllib.request.Request(f'https://api.telegram.org/bot{token}/{metodo}',
                                 data=json.dumps(corpo).encode('utf-8'),
                                 headers={'Content-Type': 'application/json; charset=utf-8'})
    try:
        with urllib.request.urlopen(req, timeout=8) as r:
            return json.loads(r.read().decode('utf-8'))
    except urllib.error.HTTPError as ex:
        # devolve a descrição do Telegram (ex.: "message is not modified"), nunca a URL com o token
        raise RuntimeError(f'{metodo} {ex.code}: {ex.read().decode("utf-8", "replace")[:200]}') from None


def esc(t):
    return (t or '').replace('&', '&amp;').replace('<', '&lt;').replace('>', '&gt;')


def trecho(t, mx):
    if not t:
        return ''
    t = re.sub(r'(?s)<pasted_content[^>]*>.*?</pasted_content>', '[colado]', t)
    m = re.findall(r'(?s)<message\b[^>]*>(.*?)</message>', t)
    if m:
        t = m[-1]
    elif re.match(r'^\s*<(wake|relay|system|project_claude_message)', t):
        t = 'mensagem do projeto'
    t = re.sub(r'<[^>]+>', ' ', t)
    t = re.sub(r'\s+', ' ', t).strip()
    return t[:mx].rstrip() + '…' if len(t) > mx else t


def main():
    evento = sys.argv[1] if len(sys.argv) > 1 else 'inicio'
    if os.environ.get('CLAUDE_NOTIFY_OFF') == '1':
        return
    token = os.environ.get('CLAUDE_NOTIFY_TG_TOKEN', '').strip()
    chat = os.environ.get('CLAUDE_NOTIFY_TG_CHAT', '').strip()
    if not token or not chat:
        return
    modo = os.environ.get('CLAUDE_NOTIFY_MODO', 'reenviar')
    mostrar = os.environ.get('CLAUDE_NOTIFY_MOSTRAR_TEXTO', '1') != '0'

    raw = (sys.stdin.read() if not sys.stdin.isatty() else '').lstrip('﻿')
    dados = json.loads(raw) if raw.strip() else {}
    sid = dados.get('session_id') or 'sem-sessao'
    sid6 = (re.sub(r'[^0-9a-fA-F]', '', sid) + '000000')[:6].lower()

    os.makedirs(os.path.join(BASE, 'estado'), exist_ok=True)
    est_path = os.path.join(BASE, 'estado', f'{sid}.json')

    def get_estado():
        try:
            with open(est_path, encoding='utf-8') as f:
                return json.load(f)
        except Exception:
            return None

    def save_estado(e):
        if chan:
            e['chan'] = chan
        with open(est_path, 'w', encoding='utf-8') as f:
            json.dump(e, f, ensure_ascii=False)

    teclado = {'inline_keyboard': [[{'text': '📱 Abrir o Claude', 'url': LINK_APP}]]}
    T = lambda metodo, corpo: tg(token, chat, metodo, corpo)

    def send(texto):
        return T('sendMessage', {'text': texto, 'parse_mode': 'HTML', 'disable_web_page_preview': True,
                                 'reply_markup': teclado})['result']['message_id']

    def update_msg(e, texto, apitar):
        if e and e.get('message_id'):
            if apitar and modo == 'reenviar':
                try:
                    T('deleteMessage', {'message_id': e['message_id']})
                except Exception:
                    pass
                return send(texto)
            try:
                T('editMessageText', {'message_id': e['message_id'], 'text': texto, 'parse_mode': 'HTML',
                                      'disable_web_page_preview': True, 'reply_markup': teclado})
                return e['message_id']
            except Exception as ex:
                if 'not modified' in str(ex):
                    return e['message_id']
        return send(texto)

    # Nome do projeto. Sessão de projeto do app (nuvem): o nome vem do pedido (<project ... name="...">)
    # ou do começo do histórico ('Project: "<nome>" (id: `chan_...`)'). Uma vez achado, fica salvo no
    # estado da sessão e vale para todas as mensagens seguintes, inclusive as que chegam sem o nome
    # (recados do coordenador, avisos do sistema). Só sessão fora de projeto usa o nome da pasta.
    prompt_bruto = dados.get('prompt') or ''
    nome_app, chan = None, None
    mm = re.search(r'<project id="(chan_[A-Za-z0-9]+)"[^>]*?\bname="([^"]{1,80})"', prompt_bruto)
    if mm:
        chan, nome_app = mm.group(1), mm.group(2)
    if not nome_app:
        try:
            with open(dados.get('transcript_path') or '', encoding='utf-8', errors='replace') as f:
                for _, linha in zip(range(200), f):
                    mm = re.search(r'Project: \\?"([^"\\]{1,80})\\?" \(id: `?(chan_[A-Za-z0-9]+)', linha)
                    if mm and mm.group(1) != '<nome>':
                        nome_app, chan = mm.group(1), mm.group(2)
                        break
                    mm = re.search(r'<project id=\\?"(chan_[A-Za-z0-9]+)\\?"[^>]*?\bname=\\?"([^"\\]{1,80})\\?"', linha)
                    if mm:
                        chan, nome_app = mm.group(1), mm.group(2)
                        break
        except Exception:
            pass
    if not nome_app:
        mm = re.search(r'<project id="(chan_[A-Za-z0-9]+)"', prompt_bruto)
        chan = chan or (mm.group(1) if mm else None)
        if chan:
            try:
                nome_app = json.loads(os.environ.get('CLAUDE_NOTIFY_PROJETOS', '{}')).get(chan)
            except Exception:
                nome_app = None
    chan = chan or (get_estado() or {}).get('chan')
    # Filtro opcional (variável CLAUDE_NOTIFY_SO_PROJETOS, JSON id chan_ -> nome): só avisa desses projetos.
    try:
        permitidos = json.loads(os.environ.get('CLAUDE_NOTIFY_SO_PROJETOS', '') or 'null')
    except Exception:
        permitidos = None
    if permitidos:
        if chan not in permitidos:
            return
        nome_app = permitidos[chan] or nome_app
    salvo = (get_estado() or {}).get('projeto')
    if nome_app:
        projeto = nome_app
    elif salvo:
        projeto = salvo  # já tinha o nome desta sessão: não troca pela pasta
    elif chan or re.match(r'^\s*<(wake|relay|coordinator-relay|system)', prompt_bruto):
        projeto = ''  # projeto do app sem nome conhecido: aviso genérico, nunca "user" ou "obsidian-vault"
    else:
        cwd = dados.get('cwd') or os.environ.get('CLAUDE_PROJECT_DIR', '')
        base = re.split(r'[\\/]\.claude[\\/]worktrees[\\/]', cwd)[0].rstrip('/\\')
        projeto = os.path.basename(base) if base else ''
        if projeto in ('user', 'root', 'home', 'workspace', 'workspaces'):
            projeto = ''  # pasta genérica da nuvem não é nome de projeto
        if dados.get('session_title'):
            projeto = ' · '.join(p for p in [projeto, dados['session_title']] if p)
    cab = f'📁 {esc(projeto)}' if projeto else ''
    juntar = lambda ls: '\n'.join(l for l in ls if l)

    acao_painel = None
    e = get_estado()
    if evento == 'inicio':
        prompt = trecho(dados.get('prompt', ''), 160) if mostrar else ''
        if e and e.get('status') in ('trabalhando', 'esperando'):
            inicio = datetime.fromisoformat(e['inicio'])
        else:
            e, inicio = None, agora()
        texto = juntar([f'⏳ Trabalhando em <b>{esc(projeto)}</b>' if projeto else '⏳ <b>Claude trabalhando</b>', ONDE,
                        f'💬 {esc(prompt)}' if prompt else '', f'🕒 começou às {inicio:%H:%M}'])
        mid = update_msg(e, texto, False) if e else send(texto)
        e = {'message_id': mid, 'inicio': inicio.isoformat(), 'status': 'trabalhando', 'prompt': prompt, 'projeto': projeto}
        save_estado(e)
        acao_painel = 'trabalhando'
    elif evento == 'precisa':
        tipo = dados.get('notification_type', '')
        if tipo and tipo not in ('permission_prompt', 'elicitation_dialog', 'elicitation_url_dialog', 'agent_needs_input'):
            return
        msg = trecho(dados.get('message', ''), 200)
        prompt = (e or {}).get('prompt', '')
        texto = juntar([f'🙋 Precisa de você em <b>{esc(projeto)}</b>' if projeto else '🙋 <b>Claude precisa de você</b>', ONDE, f'💬 {esc(prompt)}' if prompt else '',
                        f'❓ {esc(msg)}' if msg else '', 'Abra o app para responder.'])
        mid = update_msg(e, texto, True)
        e = {'message_id': mid, 'inicio': (e or {}).get('inicio', agora().isoformat()), 'status': 'esperando',
             'prompt': prompt, 'projeto': projeto}
        save_estado(e)
        acao_painel = 'esperando'
    elif evento == 'fim':
        for _ in range(8):
            if e:
                break
            time.sleep(0.5)
            e = get_estado()
        inicio = datetime.fromisoformat(e['inicio']) if e and e.get('inicio') else None
        prompt = (e or {}).get('prompt', '')
        ls = [f'✅ Concluído em <b>{esc(projeto)}</b>' if projeto else '✅ <b>Tarefa concluída</b>', ONDE, f'💬 {esc(prompt)}' if prompt else '']
        if inicio:
            mins = round((agora() - inicio).total_seconds() / 60)
            dur = 'menos de 1 min' if mins < 1 else (f'{mins} min' if mins < 60 else f'{mins // 60} h {mins % 60:02d} min')
            ls.append(f'⏱ {dur} (das {inicio:%H:%M} às {agora():%H:%M})')
        if mostrar and dados.get('last_assistant_message'):
            ls.append(f"📝 {esc(trecho(dados['last_assistant_message'], 300))}")
        update_msg(e, juntar(ls), True)
        e = {'inicio': (inicio or agora()).isoformat(), 'fim': agora().isoformat(), 'status': 'concluida',
             'prompt': prompt, 'projeto': projeto}
        save_estado(e)
        acao_painel = 'concluida'
    elif evento == 'encerrar':
        if e and e.get('status') in ('trabalhando', 'esperando'):
            e = dict(e, status='encerrada', fim=agora().isoformat())
            save_estado(e)
            acao_painel = 'encerrada'
        else:
            return
    update_painel(T, teclado, sid6, acao_painel, e or {}, projeto, permitidos)


def update_painel(T, teclado, sid6, acao, e, projeto, permitidos=None):
    # Painel fixado, compartilhado entre o PC e a nuvem: o próprio texto fixado guarda o estado.
    chat = T('getChat', {})['result']
    pin = chat.get('pinned_message') or {}
    blocos, ultimo = [], []
    for b in re.split(r'\n\s*\n', pin.get('text') or ''):
        ls = [l for l in b.split('\n') if l.strip()]
        if not ls:
            continue
        if permitidos and not any(re.search(rf'📁 {re.escape(n)}( |$)', ls[0]) for n in permitidos.values()):
            continue  # bloco de projeto fora do filtro: some do painel
        m = re.match(r'^(⏳|🙋).*#([0-9a-f]{6})\s*$', ls[0])
        if m:
            blocos.append((m.group(2), ls))
        elif ls[0].startswith('✅ Última'):
            ultimo = ls
    blocos = [b for b in blocos if b[0] != sid6]
    proj = f' · 📁 {projeto}' if projeto else ''
    if acao in ('trabalhando', 'esperando'):
        ic = '🙋 Esperando você' if acao == 'esperando' else '⏳ Trabalhando'
        ini = datetime.fromisoformat(e['inicio']).astimezone(FUSO) if e.get('inicio') else agora()
        ls = [f'{ic}{proj} · {ONDE} · #{sid6}']
        if e.get('prompt'):
            ls.append(f"💬 {e['prompt']}")
        ls.append(f'🕒 desde {ini:%H:%M}')
        blocos.append((sid6, ls))
    elif acao in ('concluida', 'encerrada'):
        como = 'sessão fechada' if acao == 'encerrada' else 'concluída'
        ultimo = [f'✅ Última: {como} às {agora():%H:%M}{proj} · {ONDE}']
        if e.get('prompt'):
            ultimo.append(f"💬 {e['prompt']}")
    # título: o do filtro; sem filtro, mantém o que já está fixado (o PC pode ter filtro em filtro.json)
    titulo = (pin.get('text') or '').split('\n', 1)[0]
    if permitidos:
        titulo = '📌 ' + ' + '.join(permitidos.values())
    elif not titulo.startswith('📌'):
        titulo = '📌 Claude: todas as sessões'
    partes = [titulo]
    partes += ['\n'.join(ls) for _, ls in blocos] if blocos else ['💤 Ocioso']
    if ultimo:
        partes.append('\n'.join(ultimo))
    partes.append(f'atualizado às {agora():%H:%M}')
    texto = '\n\n'.join(partes)
    if pin.get('message_id'):
        try:
            T('editMessageText', {'message_id': pin['message_id'], 'text': texto, 'reply_markup': teclado})
            return
        except Exception as ex:
            if 'not modified' in str(ex):
                return
    mid = T('sendMessage', {'text': texto, 'disable_notification': True, 'reply_markup': teclado})['result']['message_id']
    T('pinChatMessage', {'message_id': mid, 'disable_notification': True})


if __name__ == '__main__':
    try:
        main()
    except Exception as ex:
        try:
            os.makedirs(BASE, exist_ok=True)
            with open(os.path.join(BASE, 'erros.log'), 'a', encoding='utf-8') as f:
                f.write(f"{agora():%Y-%m-%dT%H:%M:%S} [{' '.join(sys.argv[1:])}] {type(ex).__name__}: {ex}\n")
        except Exception:
            pass
    sys.exit(0)
CLAUDE_NOTIFY_PY
python3 - <<'CLAUDE_NOTIFY_HOOKS'
import json, os
p = os.path.expanduser('~/.claude/settings.json')
try:
    s = json.load(open(p, encoding='utf-8'))
except Exception:
    s = {}
h = s.setdefault('hooks', {})
for ev, arg in [('UserPromptSubmit', 'inicio'), ('Notification', 'precisa'), ('Stop', 'fim'), ('SessionEnd', 'encerrar')]:
    lst = [g for g in h.get(ev, []) if not any('claude_notify' in x.get('command', '') for x in g.get('hooks', []))]
    lst.append({'hooks': [{'type': 'command', 'command': 'python3 "$HOME/.claude-notify/claude_notify.py" ' + arg, 'async': True, 'timeout': 30}]})
    h[ev] = lst
json.dump(s, open(p, 'w', encoding='utf-8'), indent=2, ensure_ascii=False)
CLAUDE_NOTIFY_HOOKS
echo "avisos do Claude instalados"
