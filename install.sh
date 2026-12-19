#!/usr/bin/env bash
# =============================================================================
#  install.sh  -  installa il comando "ao-lrat" (AO Linux Risk Assessment Tool)
#
#  Con un solo comando (non serve git):
#    curl -fsSL https://raw.githubusercontent.com/Leviathan1987/AO-LRAT/main/install.sh | bash
#  Oppure, dopo il git clone, dalla cartella del repository:
#    bash install.sh
#
#  Cosa fa (tutto nella home dell'utente, senza privilegi di root):
#    1. controlla il sistema (Linux, bash 4+, curl o git, tar)
#    2. scarica AO-LRAT in ~/.local/share/ao-lrat (oppure usa il repository clonato)
#    3. crea il comando ~/.local/bin/ao-lrat e, se serve, lo aggiunge al PATH
#    4. propone di avviare subito il primo assessment (configurazione guidata)
#  Poi basta scrivere:  ao-lrat      (aggiornare: ao-lrat --aggiorna, rimuovere: ao-lrat --disinstalla)
# =============================================================================
set -euo pipefail
REPO="https://github.com/Leviathan1987/AO-LRAT"
DEST="${AO_LRAT_HOME:-$HOME/.local/share/ao-lrat}"
BIN="$HOME/.local/bin"
G='\033[0;32m'; Y='\033[1;33m'; R='\033[0;31m'; N='\033[0m'
ok()   { echo -e "${G}  [OK]${N} $*"; }
warn() { echo -e "${Y}  [!]${N}  $*"; }
fail() { echo -e "${R}  [ERRORE]${N} $*"; exit 1; }

echo "AO-LRAT - installazione"
[[ "$(uname -s)" == Linux ]] || fail "Questo installatore e' per Linux (su Windows usare windows\\AO-LRAT-remoto.bat)."
(( BASH_VERSINFO[0] >= 4 )) || fail "Serve bash 4 o superiore."
command -v tar >/dev/null || fail "Manca 'tar'."
[[ $EUID -eq 0 ]] && warn "Stai installando come root: il comando sara' disponibile solo per root."

# --- 1. sorgente: repository clonato (bash install.sh) oppure download da GitHub (curl | bash)
QUI=""
if [[ -n "${BASH_SOURCE[0]:-}" && -f "${BASH_SOURCE[0]}" ]]; then
    QUI="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
fi
if [[ -n "$QUI" && -f "$QUI/AO-LRAT.sh" ]]; then
    DEST="$QUI"
    ok "Uso il repository gia' presente in $DEST"
elif [[ -d "$DEST/.git" ]] && command -v git >/dev/null; then
    git -C "$DEST" pull --ff-only -q && ok "AO-LRAT aggiornato in $DEST"
elif command -v git >/dev/null; then
    mkdir -p "$(dirname "$DEST")"
    if [[ -f "$DEST/AO-LRAT.sh" ]]; then rm -rf "$DEST.vecchio" && mv "$DEST" "$DEST.vecchio"; fi
    git clone -q --depth 1 "$REPO.git" "$DEST" && ok "AO-LRAT scaricato con git in $DEST"
    [[ -f "$DEST.vecchio/ao-lrat.conf" ]] && cp "$DEST.vecchio/ao-lrat.conf" "$DEST/" && rm -rf "$DEST.vecchio"
elif command -v curl >/dev/null || command -v wget >/dev/null; then
    T=$(mktemp -d)
    if command -v curl >/dev/null; then curl -fsSL "$REPO/archive/refs/heads/main.tar.gz" -o "$T/a.tgz"
    else wget -q "$REPO/archive/refs/heads/main.tar.gz" -O "$T/a.tgz"; fi
    mkdir -p "$DEST" && tar xzf "$T/a.tgz" -C "$DEST" --strip-components=1 && rm -rf "$T"
    ok "AO-LRAT scaricato in $DEST"
else
    fail "Servono git oppure curl/wget per scaricare AO-LRAT."
fi
chmod +x "$DEST/AO-LRAT.sh"

# --- 2. comando ao-lrat
mkdir -p "$BIN"
ln -sf "$DEST/AO-LRAT.sh" "$BIN/ao-lrat"
ok "Comando creato: $BIN/ao-lrat"
case ":$PATH:" in
    *":$BIN:"*) NUOVO_PATH=0 ;;
    *)  NUOVO_PATH=1
        [[ -f "$HOME/.bashrc" || -f "$HOME/.profile" ]] || touch "$HOME/.profile"
        for rc in "$HOME/.bashrc" "$HOME/.profile"; do
            [[ -f "$rc" ]] || continue
            grep -q 'AO-LRAT: comandi personali' "$rc" || \
                printf '\n# AO-LRAT: comandi personali in ~/.local/bin\nexport PATH="$HOME/.local/bin:$PATH"\n' >> "$rc"
        done
        export PATH="$BIN:$PATH"
        ok "Aggiunto $BIN al PATH (in ~/.bashrc e ~/.profile)" ;;
esac

echo
echo -e "${G}Installazione completata.${N} D'ora in poi basta scrivere:  ${G}ao-lrat${N}"
[[ $NUOVO_PATH -eq 1 ]] && echo "  (nei terminali gia' aperti, la prima volta: source ~/.bashrc)"
echo "  Aggiornare: ao-lrat --aggiorna    Istruzioni: ao-lrat --help    Rimuovere: ao-lrat --disinstalla"

# --- 3. primo avvio (anche con curl | bash: le domande vengono lette dal terminale)
if [[ -r /dev/tty ]] && { exec 3</dev/tty; } 2>/dev/null; then
    exec 3<&-
    read -r -p "  Avviare ora il primo assessment? [S/n]: " r </dev/tty || r=n
    if [[ ! "${r,,}" =~ ^(n|no)$ ]]; then
        exec bash "$DEST/AO-LRAT.sh" </dev/tty
    fi
fi
