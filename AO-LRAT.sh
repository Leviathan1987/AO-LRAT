#!/usr/bin/env bash
# =============================================================================
#  AO-LRAT.sh  -  AO Linux Risk Assessment Tool
#
#  Integra piu' fonti (Lynis, OpenSCAP/OVAL, gestore pacchetti, ss + Nmap,
#  chkrootkit, rkhunter, ClamAV) e produce una tabella dei rischi calcolati
#  con lo schema  RISCHIO = IMPATTO x PROBABILITA'  (scale 1-5, rischio 1-25).
#
#  Uso dentro la macchina (root):
#    sudo bash AO-LRAT.sh                       installa cio' che manca + assessment
#    sudo bash AO-LRAT.sh --no-clamav           salta ClamAV (la scansione piu' lenta)
#    sudo bash AO-LRAT.sh --solo-installazione  installa gli strumenti e si ferma
#    sudo bash AO-LRAT.sh --reinstalla          ripete l'installazione
#    sudo bash AO-LRAT.sh --pulisci             a fine assessment rimuove gli strumenti
#                                               installati dallo script
#    sudo bash AO-LRAT.sh --output /cartella    salva i risultati altrove
#    sudo bash AO-LRAT.sh --etichetta NOME      usa NOME al posto del nome host
#    sudo bash AO-LRAT.sh --anonimo             report senza nome host, IP e utente
#
#  Uso da fuori la macchina (Linux/macOS/WSL, nessun root locale):
#    bash AO-LRAT.sh --remoto <utente>@<server> [-p porta] [altre opzioni]
#    bash AO-LRAT.sh --remoto                   usa i dati di ao-lrat.conf
#        copia lo script sul server via SSH, lo esegue con sudo e riporta
#        i risultati sul PC (default ./risultati/)
#
#  Prima esecuzione: configurazione guidata (poche domande), salvata in ao-lrat.conf
#  accanto allo script; dalle volte successive basta  bash AO-LRAT.sh  e lo script
#  parte da solo (in locale con sudo, oppure sul server remoto via SSH).
#    bash AO-LRAT.sh --configura                rifa' la configurazione guidata
#    bash AO-LRAT.sh --locale                   forza l'assessment su questa macchina
#    bash AO-LRAT.sh --config FILE              usa un altro file di configurazione
#    bash AO-LRAT.sh --non-interattivo          nessuna domanda (per automazioni)
#  Le opzioni da riga di comando prevalgono sul file.
#
#  Distribuzioni: Debian/Ubuntu (apt), RHEL/Rocky/Alma/CentOS/Fedora (dnf/yum),
#                 openSUSE/SLES (zypper), Arch (pacman), Alpine (apk, parziale)
#  Risultati: <output>/AO-LRAT-<etichetta o host>-<data>/  (report .docx, .md, rischi.csv)
#  Log:       /var/log/ao-lrat.log
# =============================================================================

set -uo pipefail
VERSIONE_SCRIPT="2.0"

G='\033[0;32m'; Y='\033[1;33m'; R='\033[0;31m'; B='\033[1;34m'; N='\033[0m'
step() { echo -e "\n${B}==> $*${N}"; }
ok()   { echo -e "${G}  [OK]${N} $*"; }
warn() { echo -e "${Y}  [!]${N}  $*"; }
fail() { echo -e "${R}  [ERRORE]${N} $*"; }

# =============================================================================
#  OPZIONI (riga di comando) E CONFIGURAZIONE (ao-lrat.conf)
# =============================================================================
ARGS_ORIGINALI=("$@")
CLI_CLAMAV=""; SOLO_INST=0; REINST=0; CLI_PULISCI=""; CLI_OUT=""; REMOTO=""; CLI_PORTA=""
CLI_ETICHETTA=""; CLI_ANONIMO=""; CONF=""; CLI_LOCALE=0; CONFIGURA=0; NONINT=0
while [[ $# -gt 0 ]]; do
    case "$1" in
        --no-clamav)          CLI_CLAMAV=0 ;;
        --solo-installazione) SOLO_INST=1 ;;
        --reinstalla)         REINST=1 ;;
        --pulisci)            CLI_PULISCI=1 ;;
        --anonimo)            CLI_ANONIMO=1 ;;
        --etichetta)          CLI_ETICHETTA="${2:-}"; shift ;;
        --output)             CLI_OUT="${2:-}"; shift ;;
        --config)             CONF="${2:-}"; shift ;;
        --configura)          CONFIGURA=1 ;;
        --locale)             CLI_LOCALE=1 ;;
        --non-interattivo)    NONINT=1 ;;
        --remoto)             if [[ -n "${2:-}" && "${2}" != -* ]]; then REMOTO="$2"; shift; else REMOTO="DA_CONFIG"; fi ;;
        -p|--porta)           CLI_PORTA="${2:-}"; shift ;;
        -h|--help)            sed -n '3,/^# ====/p' "${BASH_SOURCE[0]}" 2>/dev/null | sed '$d'; exit 0 ;;
        *) echo "Opzione sconosciuta: $1  (usa --help)"; exit 1 ;;
    esac
    shift
done
SELF="${BASH_SOURCE[0]}"
si() { [[ "${1,,}" =~ ^(1|si|sì|s|yes|y|true)$ ]]; }

# --- Lettura sicura di ao-lrat.conf: solo righe CHIAVE=valore con chiavi note (nessun codice eseguito)
CHIAVI="MODALITA SERVER_UTENTE SERVER_INDIRIZZO SERVER_PORTA CARTELLA_OUTPUT_SERVER CARTELLA_RISULTATI_PC ETICHETTA ANONIMO NO_CLAMAV PULISCI"
for k in $CHIAVI; do printf -v "CFG_$k" '%s' ""; done
[[ -z "$CONF" ]] && CONF="$(cd "$(dirname "$SELF")" 2>/dev/null && pwd)/ao-lrat.conf"
carica_conf() {
    [[ -f "$CONF" ]] || return 1
    local riga k v
    while IFS= read -r riga || [[ -n "$riga" ]]; do
        riga="${riga%$'\r'}"
        [[ "$riga" =~ ^[[:space:]]*(#|$) ]] && continue
        if [[ "$riga" =~ ^[[:space:]]*([A-Z_]+)[[:space:]]*=[[:space:]]*\"?([^\"]*)\"?[[:space:]]*$ ]]; then
            k="${BASH_REMATCH[1]}"; v="${BASH_REMATCH[2]}"
            [[ " $CHIAVI " == *" $k "* ]] && printf -v "CFG_$k" '%s' "$v"
        fi
    done < "$CONF"
}
if [[ $NONINT -eq 0 ]]; then     # in esecuzione remota il server non usa file locali: riceve le opzioni
    if ! carica_conf && [[ "$CONF" != */ao-lrat.conf ]]; then echo "File di configurazione non trovato: $CONF"; exit 1; fi
fi

# --- Configurazione guidata: alla prima esecuzione (o con --configura) chiede i dati principali,
#     li salva in ao-lrat.conf e prosegue. Dalle volte successive lo script parte senza domande.
chiedi() {   # chiedi VARIABILE "domanda" "default"
    local r; read -r -p "  $2${3:+ [$3]}: " r </dev/tty; printf -v "$1" '%s' "${r:-$3}"
}
chiedi_sn() {   # chiedi_sn VARIABILE "domanda" default(si|no)
    local r d=$3 suggerimento="s/N"; [[ $d == si ]] && suggerimento="S/n"
    read -r -p "  $2 [$suggerimento]: " r </dev/tty; r="${r:-$d}"
    if si "$r"; then printf -v "$1" si; else printf -v "$1" no; fi
}
configurazione_guidata() {
    echo
    echo "=================================================================="
    echo "  AO-LRAT - configurazione guidata"
    echo "  Le risposte vengono salvate in: $CONF"
    echo "  (Invio = valore tra parentesi; si rifà con: bash AO-LRAT.sh --configura)"
    echo "=================================================================="
    local m="${CFG_MODALITA:-}" d=1
    [[ $m == remoto ]] && d=2
    echo "  Quale computer vuoi analizzare?"
    echo "    1) QUESTO computer ($(hostname)), quello su cui stai scrivendo"
    echo "       -> scegli 1 se hai lanciato lo script dentro il server/la VM da analizzare"
    echo "    2) un ALTRO computer, raggiunto via SSH da qui"
    echo "       -> scegli 2 se lo hai lanciato dal tuo PC per analizzare un server a distanza"
    chiedi m "Scrivi 1 o 2 e premi Invio (solo Invio = 1)" "$d"
    [[ $m == 1 || $m == 2 ]] || { echo "  Risposta non valida: scrivi 1 o 2."; exit 1; }
    if [[ $m == 2 ]]; then
        CFG_MODALITA="remoto"
        chiedi CFG_SERVER_UTENTE    "Utente SSH sul server (con sudo)" "$CFG_SERVER_UTENTE"
        chiedi CFG_SERVER_INDIRIZZO "Indirizzo IP o nome del server"    "$CFG_SERVER_INDIRIZZO"
        chiedi CFG_SERVER_PORTA     "Porta SSH"                         "${CFG_SERVER_PORTA:-22}"
        chiedi CFG_CARTELLA_RISULTATI_PC "Cartella su questo PC per i risultati" "${CFG_CARTELLA_RISULTATI_PC:-./risultati}"
    else
        CFG_MODALITA="locale"
        chiedi CFG_CARTELLA_OUTPUT_SERVER "Cartella per i risultati (Invio = home dell'utente)" "$CFG_CARTELLA_OUTPUT_SERVER"
    fi
    chiedi    CFG_ETICHETTA "Nome della macchina nel report (Invio = nome host)" "$CFG_ETICHETTA"
    chiedi_sn CFG_ANONIMO   "Report anonimo (senza nome host, IP e utente)?"     "${CFG_ANONIMO:-no}"
    chiedi_sn CFG_NO_CLAMAV "Saltare ClamAV (la scansione piu' lenta)?"          "${CFG_NO_CLAMAV:-no}"
    chiedi_sn CFG_PULISCI   "Rimuovere gli strumenti installati a fine assessment?" "${CFG_PULISCI:-no}"
    if [[ $CFG_MODALITA == remoto && ( -z "$CFG_SERVER_UTENTE" || -z "$CFG_SERVER_INDIRIZZO" ) ]]; then
        echo "  Utente e indirizzo del server sono obbligatori: configurazione non salvata."; exit 1
    fi
    umask 077
    if ! cat > "$CONF" <<EOF
# ao-lrat.conf - creato dalla configurazione guidata il $(date '+%d/%m/%Y %H:%M')
# Modificabile a mano (vedi ao-lrat.conf.example) o rifacendo: bash AO-LRAT.sh --configura
# Escluso da git: i dati inseriti qui non finiscono nel repository.
MODALITA=$CFG_MODALITA
SERVER_UTENTE=$CFG_SERVER_UTENTE
SERVER_INDIRIZZO=$CFG_SERVER_INDIRIZZO
SERVER_PORTA=$CFG_SERVER_PORTA
CARTELLA_OUTPUT_SERVER=$CFG_CARTELLA_OUTPUT_SERVER
CARTELLA_RISULTATI_PC=$CFG_CARTELLA_RISULTATI_PC
ETICHETTA=$CFG_ETICHETTA
ANONIMO=$CFG_ANONIMO
NO_CLAMAV=$CFG_NO_CLAMAV
PULISCI=$CFG_PULISCI
EOF
    then echo "  Impossibile scrivere $CONF (permessi?)"; exit 1; fi
    [[ -n "${SUDO_USER:-}" ]] && chown "$SUDO_USER" "$CONF" 2>/dev/null
    echo -e "\n  ${G}Configurazione salvata.${N} Le prossime volte basta: bash AO-LRAT.sh"
}
INTERATTIVO=0; [[ $NONINT -eq 0 && -t 0 && -t 1 && -r /dev/tty ]] && INTERATTIVO=1
if [[ $CONFIGURA -eq 1 ]] || { [[ $INTERATTIVO -eq 1 && ! -f "$CONF" && -z "$REMOTO" && $CLI_LOCALE -eq 0 && $SOLO_INST -eq 0 ]]; }; then
    [[ $INTERATTIVO -eq 1 ]] || { echo "La configurazione guidata richiede un terminale interattivo."; exit 1; }
    configurazione_guidata
fi

# --- valori effettivi: riga di comando > ao-lrat.conf > default
DO_CLAMAV=1;  { [[ "$CLI_CLAMAV" == 0 ]] || si "$CFG_NO_CLAMAV"; } && DO_CLAMAV=0
PULISCI=0;    { [[ "$CLI_PULISCI" == 1 ]] || si "$CFG_PULISCI"; } && PULISCI=1
ANONIMO=0;    { [[ "$CLI_ANONIMO" == 1 ]] || si "$CFG_ANONIMO"; } && ANONIMO=1
ETICHETTA="${CLI_ETICHETTA:-$CFG_ETICHETTA}"
ETICHETTA="${ETICHETTA//[^A-Za-z0-9._-]/-}"                 # solo caratteri sicuri per nomi di file
PORTA="${CLI_PORTA:-${CFG_SERVER_PORTA:-22}}"
OUT_BASE="${CLI_OUT:-$CFG_CARTELLA_OUTPUT_SERVER}"
# modalita': --remoto / --locale da riga di comando, altrimenti quella salvata in ao-lrat.conf
[[ -z "$REMOTO" && $CLI_LOCALE -eq 0 && "$CFG_MODALITA" == remoto ]] && REMOTO="DA_CONFIG"
if [[ -f "$CONF" && $NONINT -eq 0 ]]; then
    if [[ -n "$REMOTO" ]]; then echo -e "${B}AO-LRAT${N}: assessment remoto (configurazione: $CONF)"
    else echo -e "${B}AO-LRAT${N}: assessment su questa macchina (configurazione: $CONF)"; fi
fi

# =============================================================================
#  MODALITA' REMOTA: si esegue sul PC dell'operatore, entra nel server via SSH
# =============================================================================
if [[ -n "$REMOTO" ]]; then
    if [[ "$REMOTO" == DA_CONFIG ]]; then
        if [[ -z "$CFG_SERVER_UTENTE" || -z "$CFG_SERVER_INDIRIZZO" ]]; then
            fail "Indicare il server: --remoto <utente>@<server>, oppure compilare SERVER_UTENTE e SERVER_INDIRIZZO in ao-lrat.conf"
            exit 1
        fi
        REMOTO="${CFG_SERVER_UTENTE}@${CFG_SERVER_INDIRIZZO}"
    fi
    [[ "$REMOTO" == *@* ]] || { fail "Formato: --remoto <utente>@<server>"; exit 1; }
    for c in ssh scp; do command -v $c >/dev/null || { fail "Serve '$c' sul PC locale."; exit 1; }; done
    [[ -f "$SELF" ]] || { fail "In modalita' remota lancia lo script da file (bash AO-LRAT.sh --remoto ...)."; exit 1; }
    # opzioni da trasmettere allo script sul server (il file di configurazione resta sul PC)
    OPZ=()
    [[ $DO_CLAMAV -eq 0 ]] && OPZ+=(--no-clamav)
    [[ $PULISCI -eq 1 ]]   && OPZ+=(--pulisci)
    [[ $ANONIMO -eq 1 ]]   && OPZ+=(--anonimo)
    [[ $SOLO_INST -eq 1 ]] && OPZ+=(--solo-installazione)
    [[ $REINST -eq 1 ]]    && OPZ+=(--reinstalla)
    [[ -n "$ETICHETTA" ]]  && OPZ+=(--etichetta "$ETICHETTA")
    if [[ -n "$OUT_BASE" ]]; then DEST_SRV=$(printf '%q' "$OUT_BASE"); else DEST_SRV='$HOME/AO-LRAT-risultati'; fi
    LOCALE="${CFG_CARTELLA_RISULTATI_PC:-./risultati}"
    [[ "$LOCALE" == ./* && -f "$CONF" ]] && LOCALE="$(dirname "$CONF")/${LOCALE#./}"   # relativa alla cartella dello script
    # una sola connessione SSH riutilizzata: la password viene chiesta una volta
    CTRL="/tmp/ao-lrat-ssh-$$"
    SSHO=(-p "$PORTA" -o ControlMaster=auto -o ControlPath="$CTRL" -o ControlPersist=120)
    SCPO=(-P "$PORTA" -o ControlMaster=auto -o ControlPath="$CTRL" -o ControlPersist=120)
    step "Connessione al server (porta $PORTA)"
    ssh "${SSHO[@]}" "$REMOTO" true || { fail "Connessione SSH non riuscita."; exit 1; }
    ok "Connesso"
    step "Copia dello script sul server"
    scp -q "${SCPO[@]}" "$SELF" "$REMOTO:/tmp/AO-LRAT.sh" || { fail "Copia non riuscita."; exit 1; }
    ok "Copiato in /tmp/AO-LRAT.sh"
    step "Esecuzione sul server (sudo chiedera' la password dell'utente remoto)"
    OPZ_TXT=""; [[ ${#OPZ[@]} -gt 0 ]] && OPZ_TXT=$(printf '%q ' "${OPZ[@]}")   # niente argomenti vuoti
    ssh -t "${SSHO[@]}" "$REMOTO" "sudo bash /tmp/AO-LRAT.sh --non-interattivo --locale ${OPZ_TXT}--output $DEST_SRV"
    DIR_REMOTO=$(ssh "${SSHO[@]}" "$REMOTO" "ls -td $DEST_SRV/AO-LRAT-* 2>/dev/null | head -1")
    if [[ -z "$DIR_REMOTO" ]]; then
        warn "Nessuna cartella di risultati trovata sul server."
        ssh "${SSHO[@]}" -O exit "$REMOTO" 2>/dev/null; exit 1
    fi
    step "Recupero dei risultati"
    mkdir -p "$LOCALE"
    scp -rq "${SCPO[@]}" "$REMOTO:$DIR_REMOTO" "$LOCALE/" && ok "Risultati in: $(cd "$LOCALE" && pwd)/$(basename "$DIR_REMOTO")"
    ssh "${SSHO[@]}" -O exit "$REMOTO" 2>/dev/null
    ls -1 "$LOCALE/$(basename "$DIR_REMOTO")" 2>/dev/null
    exit 0
fi

# =============================================================================
#  MODALITA' LOCALE: controlli iniziali e rilevamento della distribuzione
# =============================================================================
if [[ $EUID -ne 0 ]]; then
    if command -v sudo >/dev/null && [[ $INTERATTIVO -eq 1 ]]; then
        echo "Servono i privilegi di amministratore: rilancio con sudo (verra' chiesta la password)."
        ARGS_SUDO=(); for x in "${ARGS_ORIGINALI[@]}"; do [[ $x == --configura ]] || ARGS_SUDO+=("$x"); done
        exec sudo bash "$SELF" --config "$CONF" --locale "${ARGS_SUDO[@]}"
    fi
    fail "Lancia lo script con sudo:  sudo bash AO-LRAT.sh   (oppure da fuori: bash AO-LRAT.sh --remoto <utente>@<server>)"
    exit 1
fi

OSREL="${AUDIT_TEST_OSREL:-/etc/os-release}"     # AUDIT_TEST_OSREL: solo per i test
[[ -r "$OSREL" ]] || { fail "$OSREL non trovato: distribuzione non riconoscibile."; exit 1; }
# shellcheck disable=SC1090
. "$OSREL"
ID="${ID:-unknown}"; VERSION_ID="${VERSION_ID:-}"; VER_MAJ="${VERSION_ID%%.*}"
CODENAME="${VERSION_CODENAME:-}"
case " ${ID} ${ID_LIKE:-} " in
    *" debian "*|*" ubuntu "*)                           FAM=debian; PM=apt ;;
    *" rhel "*|*" fedora "*|*" centos "*)                FAM=rhel;   PM=dnf ;;
    *" suse "*|*" opensuse "*|*" sles "*|*opensuse-*)   FAM=suse;   PM=zypper ;;
    *" arch "*)                                          FAM=arch;   PM=pacman ;;
    *" alpine "*)                                        FAM=alpine; PM=apk ;;
    *) fail "Distribuzione non supportata: ${PRETTY_NAME:-$ID}"; exit 1 ;;
esac
[[ $PM == dnf ]] && ! command -v dnf >/dev/null && command -v yum >/dev/null && PM=yum

AUDIT_DIR=/opt/ao-lrat
[[ -d /opt/audit && ! -d "$AUDIT_DIR" ]] && mv /opt/audit "$AUDIT_DIR"   # migrazione dalla versione precedente
mkdir -p "$AUDIT_DIR"
LOG=/var/log/ao-lrat.log
exec > >(tee -a "$LOG") 2>&1
echo "===== $(date '+%F %T') - AO-LRAT $VERSIONE_SCRIPT su $(hostname) ====="
step "Sistema: ${PRETTY_NAME:-$ID}  |  famiglia: $FAM  |  gestore pacchetti: $PM"

# =============================================================================
#  ASTRAZIONE DEL GESTORE PACCHETTI
# =============================================================================
pkg_update() {
    case $PM in
        apt)     apt-get update -q ;;
        dnf|yum) $PM -q makecache ;;
        zypper)  zypper --non-interactive --quiet refresh ;;
        pacman)  pacman -Sy --noconfirm ;;
        apk)     apk update ;;
    esac
}
pkg_install() {
    case $PM in
        apt)     DEBIAN_FRONTEND=noninteractive apt-get install -y -q "$@" ;;
        dnf|yum) $PM install -y -q "$@" ;;
        zypper)  zypper --non-interactive install --no-recommends "$@" ;;
        pacman)  pacman -S --noconfirm --needed "$@" ;;
        apk)     apk add "$@" ;;
    esac
}
pkg_remove() {
    case $PM in
        apt)     DEBIAN_FRONTEND=noninteractive apt-get purge -y -q "$@" ;;
        dnf|yum) $PM remove -y -q "$@" ;;
        zypper)  zypper --non-interactive remove "$@" ;;
        pacman)  pacman -Rns --noconfirm "$@" ;;
        apk)     apk del "$@" ;;
    esac
}
pkg_lista() {
    case $PM in
        apt)     dpkg-query -W -f='${Package}\n' ;;
        dnf|yum|zypper) rpm -qa --qf '%{NAME}\n' ;;
        pacman)  pacman -Qq ;;
        apk)     apk info 2>/dev/null ;;
    esac | sort -u
}
# nome del/i pacchetto/i per ogni strumento, per famiglia
pkg_nome() {
    case "$1:$PM" in
        base:apt)        echo "ca-certificates curl tar gzip bzip2 iproute2 python3" ;;
        base:dnf|base:yum) echo "ca-certificates curl tar gzip bzip2 iproute python3" ;;
        base:zypper)     echo "ca-certificates curl tar gzip bzip2 iproute2 python3" ;;
        base:pacman)     echo "ca-certificates curl tar gzip bzip2 iproute2 python" ;;
        base:apk)        echo "ca-certificates curl tar gzip bzip2 iproute2 python3" ;;
        chkrootkit:*)    [[ $PM == pacman ]] || echo "chkrootkit" ;;        # Arch: solo AUR
        rkhunter:*)      echo "rkhunter" ;;
        clamav:apt)      echo "clamav clamav-freshclam" ;;
        clamav:dnf|clamav:yum) echo "clamav clamav-update" ;;
        clamav:apk)      echo "clamav freshclam" ;;
        clamav:*)        echo "clamav" ;;
        openscap:apt)    echo "openscap-scanner" ;;
        openscap:dnf|openscap:yum) echo "openscap-scanner" ;;
        openscap:zypper) echo "openscap-utils" ;;
        openscap:*)      echo "" ;;                                         # Arch/Alpine: non disponibile
        nmap:*)          echo "nmap" ;;
    esac
}

# =============================================================================
#  FASE 1 - INSTALLAZIONE
# =============================================================================
installa() {
    local ERR=()
    step "1.1  Aggiornamento indici dei pacchetti"
    pkg_update || { fail "Aggiornamento indici non riuscito: rete/DNS/proxy?"; return 1; }

    if [[ $FAM == rhel && $ID != fedora ]]; then
        step "1.2  Repository EPEL (chkrootkit, rkhunter, ClamAV)"
        if ! rpm -q epel-release >/dev/null 2>&1; then
            pkg_install epel-release || \
            pkg_install "https://dl.fedoraproject.org/pub/epel/epel-release-latest-${VER_MAJ}.noarch.rpm" || \
            warn "EPEL non installato: alcuni strumenti potrebbero mancare"
        fi
        # alcune dipendenze EPEL stanno in CRB/PowerTools (Rocky/Alma/CentOS)
        $PM config-manager --set-enabled crb >/dev/null 2>&1 || \
        $PM config-manager --set-enabled powertools >/dev/null 2>&1 || true
        $PM -q makecache >/dev/null 2>&1
        ok "EPEL pronto"
    fi

    step "1.3  Pacchetti di base e strumenti"
    # shellcheck disable=SC2046
    pkg_install $(pkg_nome base) || ERR+=("base")
    for t in chkrootkit rkhunter clamav openscap nmap; do
        local nomi; nomi=$(pkg_nome $t)
        if [[ -z "$nomi" ]]; then warn "$t: non disponibile nei repository di $PM, saltato"; continue; fi
        # shellcheck disable=SC2086
        if pkg_install $nomi; then ok "$t installato"; else warn "$t: installazione non riuscita"; ERR+=("$t"); fi
    done

    step "1.4  Lynis (ultima versione da GitHub, senza installazione)"
    local TAG
    TAG=$(curl -fsSL https://api.github.com/repos/CISOfy/lynis/releases/latest 2>/dev/null \
          | grep -m1 '"tag_name"' | cut -d'"' -f4)
    if [[ -n "$TAG" ]] && curl -fsSL "https://github.com/CISOfy/lynis/archive/refs/tags/${TAG}.tar.gz" -o /tmp/lynis.tgz; then
        rm -rf "$AUDIT_DIR/lynis" && mkdir -p "$AUDIT_DIR/lynis"
        tar xzf /tmp/lynis.tgz -C "$AUDIT_DIR/lynis" --strip-components=1 && rm -f /tmp/lynis.tgz
        chown -R 0:0 "$AUDIT_DIR/lynis"     # Lynis rifiuta di girare con file non di root
        ok "Lynis $TAG in $AUDIT_DIR/lynis"
    else
        warn "Download da GitHub non riuscito: provo il pacchetto della distribuzione"
        pkg_install lynis && ok "Lynis installato dal gestore pacchetti" || ERR+=("lynis")
    fi

    step "1.5  Aggiornamento dei dati (firme e database)"
    if command -v rkhunter >/dev/null; then
        if [[ $FAM == debian && -f /etc/rkhunter.conf ]]; then
            # su Debian/Ubuntu WEB_CMD="/bin/false" impedisce "rkhunter --update"
            [[ -f /etc/rkhunter.conf.orig ]] || cp /etc/rkhunter.conf /etc/rkhunter.conf.orig
            sed -i -E 's|^#?UPDATE_MIRRORS=.*|UPDATE_MIRRORS=1|; s|^#?MIRRORS_MODE=.*|MIRRORS_MODE=0|; s|^WEB_CMD=.*|WEB_CMD=""|' /etc/rkhunter.conf
        fi
        rkhunter --update --nocolors || warn "rkhunter --update ha dato avvisi (spesso normale)"
        echo "  Creazione della baseline rkhunter: calcola l'hash dei file di sistema, puo' richiedere alcuni minuti senza output..."
        rkhunter --propupd --nocolors && ok "Baseline rkhunter creata" || ERR+=("rkhunter baseline")
    fi
    if command -v freshclam >/dev/null; then
        for s in clamav-freshclam freshclam clamav-freshclam.service; do systemctl stop "$s" 2>/dev/null; done
        [[ -f /etc/freshclam.conf ]] && sed -i 's/^Example/#Example/' /etc/freshclam.conf
        echo "  Download delle firme ClamAV (circa 300 MB): puo' richiedere alcuni minuti..."
        freshclam && ok "Firme ClamAV aggiornate" || { warn "freshclam non riuscito"; ERR+=("freshclam"); }
    fi

    [[ ${#ERR[@]} -eq 0 ]] && ok "Installazione completata" || warn "Installazione con problemi in: ${ERR[*]}"
    return 0
}

lynis_cmd() {
    if [[ -x "$AUDIT_DIR/lynis/lynis" ]]; then echo "$AUDIT_DIR/lynis/lynis"
    elif command -v lynis >/dev/null; then command -v lynis; fi
}

MANCANTI=()
[[ -z "$(lynis_cmd)" ]] && MANCANTI+=("lynis")
for t in chkrootkit rkhunter clamscan oscap nmap python3 ss curl; do command -v $t >/dev/null || MANCANTI+=("$t"); done

PKG_PRIMA="$AUDIT_DIR/pacchetti-prima.txt"
if [[ $REINST -eq 1 || ${#MANCANTI[@]} -gt 0 ]]; then
    step "FASE 1 - Installazione strumenti"
    [[ ${#MANCANTI[@]} -gt 0 ]] && echo "  Mancano: ${MANCANTI[*]}"
    [[ -f "$PKG_PRIMA" ]] || pkg_lista > "$PKG_PRIMA"      # elenco pacchetti PRIMA dello script
    installa || { fail "Installazione interrotta."; exit 1; }
    comm -13 "$PKG_PRIMA" <(pkg_lista) > "$AUDIT_DIR/pacchetti-aggiunti.txt"
else
    step "FASE 1 - Strumenti gia' presenti: salto l'installazione (--reinstalla per forzarla)"
fi
[[ $SOLO_INST -eq 1 ]] && { echo -e "\n${G}Solo installazione richiesta: fatto.${N}"; exit 0; }

# =============================================================================
#  FASE 2 - RACCOLTA DATI DALLE FONTI
# =============================================================================
UTENTE="${SUDO_USER:-root}"
HOME_UTENTE=$(getent passwd "$UTENTE" 2>/dev/null | cut -d: -f6); HOME_UTENTE="${HOME_UTENTE:-/root}"
HOST=$(hostname); DATA=$(date +%Y-%m-%d_%H%M)
NOME="${ETICHETTA:-$HOST}"; [[ $ANONIMO -eq 1 && -z "$ETICHETTA" ]] && NOME="macchina"
[[ -z "$OUT_BASE" ]] && OUT_BASE="$HOME_UTENTE"
mkdir -p "$OUT_BASE" || { fail "Cartella di output non utilizzabile: $OUT_BASE"; exit 1; }
OUT="${OUT_BASE%/}/AO-LRAT-${NOME}-${DATA}"; RAW="$OUT/output-grezzi"; mkdir -p "$RAW"
declare -A STATO

step "FASE 2 - Raccolta dati"

step "2.1  Lynis (configurazione e hardening)"
LYN=$(lynis_cmd)
if [[ -n "$LYN" ]]; then
    ( cd "$(dirname "$LYN")" && "$LYN" audit system --quick --no-colors ) 2>&1 | tee "$RAW/lynis-schermo.txt"
    cp /var/log/lynis.log /var/log/lynis-report.dat "$RAW/" 2>/dev/null
    STATO[lynis]="eseguito"
else STATO[lynis]="non disponibile"; warn "Lynis non disponibile"; fi

step "2.2  Vulnerabilita' note: definizioni OVAL della distribuzione"
OVAL_URL=""
case "$ID" in
    ubuntu)    OVAL_URL="https://security-metadata.canonical.com/oval/com.ubuntu.${CODENAME}.usn.oval.xml.bz2" ;;
    debian)    OVAL_URL="https://www.debian.org/security/oval/oval-definitions-${CODENAME}.xml.bz2" ;;
    rhel|centos) OVAL_URL="https://security.access.redhat.com/data/oval/v2/RHEL${VER_MAJ}/rhel-${VER_MAJ}.oval.xml.bz2" ;;
    almalinux) OVAL_URL="https://security.almalinux.org/oval/org.almalinux.alsa-${VER_MAJ}.xml.bz2" ;;
    opensuse-leap) OVAL_URL="https://security-data.suse.com/oval/opensuse.leap.${VERSION_ID}-patch.xml.gz" ;;
    opensuse-tumbleweed) OVAL_URL="https://security-data.suse.com/oval/opensuse.tumbleweed-patch.xml.gz" ;;
    sles|sled) OVAL_URL="https://security-data.suse.com/oval/suse.linux.enterprise.${VER_MAJ}-patch.xml.gz" ;;
esac
OVAL_XML=""
if [[ -z "$OVAL_URL" ]]; then
    STATO[oval]="non disponibile per ${ID}"
    warn "Nessuna fonte OVAL ufficiale per ${PRETTY_NAME:-$ID}: si usano gli aggiornamenti in sospeso"
elif ! command -v oscap >/dev/null; then
    STATO[oval]="oscap non disponibile"; warn "oscap non disponibile"
else
    mkdir -p "$AUDIT_DIR/oval"
    F="$AUDIT_DIR/oval/$(basename "$OVAL_URL")"; OVAL_XML="${F%.*}"
    if [[ ! -s "$OVAL_XML" || -n $(find "$OVAL_XML" -mmin +1440 2>/dev/null) ]]; then
        echo "  Download: $OVAL_URL"
        if curl -fSL --progress-bar "$OVAL_URL" -o "$F"; then
            case "$F" in *.bz2) bunzip2 -f "$F" ;; *.gz) gunzip -f "$F" ;; esac
        elif [[ $ID == debian ]] && curl -fSL "${OVAL_URL%.bz2}" -o "$OVAL_XML"; then :
        else OVAL_XML=""; fi
    fi
    if [[ -s "$OVAL_XML" ]]; then
        oscap oval eval --report "$OUT/oval-report.html" --results "$RAW/oval-results.xml" "$OVAL_XML" \
            2>&1 | tee "$RAW/oval-schermo.txt" | grep -E 'true$' || true
        STATO[oval]="eseguito ($(basename "$OVAL_XML"))"
    else
        STATO[oval]="download non riuscito"; warn "Definizioni OVAL non scaricate"
    fi
fi

step "2.3  Aggiornamenti in sospeso (gestore pacchetti)"
[[ $PM != pacman ]] && pkg_update >/dev/null 2>&1      # indici aggiornati (pacman: si usa checkupdates)
{
    TOT=0; SEC=0
    case $PM in
        apt)
            L=$(apt-get -s -q dist-upgrade 2>/dev/null | grep '^Inst' || true)
            TOT=$(grep -c . <<<"$L"); SEC=$(grep -ci 'security' <<<"$L")
            echo "TOTALE=$TOT"; echo "SICUREZZA=$SEC"
            grep -i 'security' <<<"$L" | awk '{print "PKG_SEC=" $2}'
            grep -vi 'security' <<<"$L" | awk 'NF{print "PKG=" $2}' ;;
        dnf|yum)
            S=$($PM -q updateinfo list --security 2>/dev/null | awk 'NF>=3{print $3}' | sort -u)
            A=$($PM -q check-update 2>/dev/null | awk 'NF==3 && $1 ~ /\./{print $1}' | sort -u)
            echo "TOTALE=$(grep -c . <<<"$A")"; echo "SICUREZZA=$(grep -c . <<<"$S")"
            sed 's/^/PKG_SEC=/' <<<"$S" | grep -v '=$'; sed 's/^/PKG=/' <<<"$A" | grep -v '=$' ;;
        zypper)
            S=$(zypper --non-interactive --quiet list-patches --category security 2>/dev/null | grep -c '| security')
            A=$(zypper --non-interactive --quiet list-updates 2>/dev/null | grep -c '^v ')
            echo "TOTALE=$A"; echo "SICUREZZA=$S" ;;
        pacman)
            A=$( (command -v checkupdates >/dev/null && checkupdates) 2>/dev/null || pacman -Qu 2>/dev/null)
            echo "TOTALE=$(grep -c . <<<"$A")"; echo "SICUREZZA=n/d"; awk 'NF{print "PKG=" $1}' <<<"$A" ;;
        apk)
            A=$(apk version -l '<' 2>/dev/null | tail -n +2)
            echo "TOTALE=$(grep -c . <<<"$A")"; echo "SICUREZZA=n/d" ;;
    esac
} > "$RAW/aggiornamenti.txt" 2>/dev/null
cat "$RAW/aggiornamenti.txt" | grep -E '^(TOTALE|SICUREZZA)='
STATO[aggiornamenti]="eseguito ($PM)"

step "2.4  Esposizione di rete: porte in ascolto (ss) e servizi (Nmap)"
if command -v ss >/dev/null; then
    ss -tulpn 2>/dev/null | tail -n +2 | tee "$RAW/ss-ascolto.txt"; STATO[ss]="eseguito"
else STATO[ss]="non disponibile"; fi
if command -v nmap >/dev/null; then
    nmap -sV -p- --open -oN "$RAW/nmap-localhost.txt" localhost 2>&1; STATO[nmap]="eseguito"
else STATO[nmap]="non disponibile"; warn "Nmap non disponibile"; fi
{
    FW="assente"
    if command -v ufw >/dev/null && grep -q 'Status: active' <<<"$(ufw status 2>/dev/null)"; then FW="ufw"
    elif systemctl is-active --quiet firewalld 2>/dev/null; then FW="firewalld"
    elif command -v nft >/dev/null && grep -qE 'hook input.*policy drop|hook input.*drop;' <<<"$(nft list ruleset 2>/dev/null)"; then FW="nftables"
    elif command -v iptables >/dev/null && grep -qE '^-P INPUT (DROP|REJECT)' <<<"$(iptables -S INPUT 2>/dev/null)"; then FW="iptables"
    fi
    echo "FIREWALL=$FW"
} > "$RAW/firewall.txt"
cat "$RAW/firewall.txt"; STATO[firewall]="eseguito"

step "2.5  Rootkit: chkrootkit"
if command -v chkrootkit >/dev/null; then chkrootkit 2>&1 | tee "$RAW/chkrootkit.txt"; STATO[chkrootkit]="eseguito"
else STATO[chkrootkit]="non disponibile"; warn "chkrootkit non disponibile"; fi

step "2.6  Rootkit e integrita': rkhunter"
if command -v rkhunter >/dev/null; then
    rkhunter --check --sk --nocolors 2>&1 | tee "$RAW/rkhunter-schermo.txt"
    cp /var/log/rkhunter.log "$RAW/" 2>/dev/null; STATO[rkhunter]="eseguito"
else STATO[rkhunter]="non disponibile"; warn "rkhunter non disponibile"; fi

step "2.7  Malware: ClamAV"
if [[ $DO_CLAMAV -eq 1 ]] && command -v clamscan >/dev/null; then
    echo "  (puo' richiedere diversi minuti: viene mostrato ogni file analizzato)"
    clamscan -r --log="$RAW/clamav.txt" /home /root /etc /tmp /var/tmp /opt /srv 2>&1
    STATO[clamav]="eseguito"
elif [[ $DO_CLAMAV -eq 0 ]]; then STATO[clamav]="saltato (--no-clamav)"
else STATO[clamav]="non disponibile"; warn "ClamAV non disponibile"; fi

# =============================================================================
#  FASE 3 - ANALISI DEL RISCHIO E REPORT
# =============================================================================
step "FASE 3 - Calcolo del rischio (impatto x probabilita') e report"
{ for k in "${!STATO[@]}"; do echo "$k=${STATO[$k]}"; done; } > "$RAW/stato-fonti.txt"
case $PM in
    apt) CMD_AGG="sudo apt update && sudo apt full-upgrade" ;;
    dnf|yum) CMD_AGG="sudo $PM upgrade --security" ;;
    zypper) CMD_AGG="sudo zypper patch --category security" ;;
    pacman) CMD_AGG="sudo pacman -Syu" ;;
    apk) CMD_AGG="sudo apk upgrade" ;;
esac

if ! command -v python3 >/dev/null; then
    warn "python3 non disponibile: niente analisi automatica, restano gli output grezzi in $RAW"
else
if [[ $ANONIMO -eq 1 ]]; then R_HOST="$NOME"; R_IP="(omesso)"; R_UT="(omesso)"
else R_HOST="$NOME"; R_IP="$(hostname -I 2>/dev/null || hostname -i)"; R_UT="$UTENTE"; fi
export A_OUT="$OUT" A_RAW="$RAW" A_HOST="$R_HOST" A_OS="${PRETTY_NAME:-$ID}" A_KERNEL="$(uname -r)" \
       A_IP="$R_IP" A_DATA="$(date '+%d/%m/%Y %H:%M')" A_UTENTE="$R_UT" \
       A_CMD_AGG="$CMD_AGG" A_PM="$PM" A_VER="$VERSIONE_SCRIPT" A_NOMEFILE="report-${NOME}-${DATA}"
python3 - <<'PY'
# -*- coding: utf-8 -*-
"""Analisi del rischio: legge gli output grezzi, assegna impatto e probabilità
(scale 1-5) a ogni rilevazione, calcola rischio = impatto x probabilità e
genera tabella a schermo, rischi.csv, report.md e report .docx (senza pandoc)."""
import os, re, csv, zipfile, datetime
import xml.etree.ElementTree as ET
from xml.sax.saxutils import escape

E = os.environ
OUT, RAW = E["A_OUT"], E["A_RAW"]

def leggi(nome):
    try:
        with open(os.path.join(RAW, nome), encoding="utf-8", errors="replace") as f:
            return f.read()
    except OSError:
        return ""

def kv(testo):
    d = {}
    for r in testo.splitlines():
        if "=" in r:
            k, v = r.split("=", 1); d.setdefault(k.strip(), v.strip())
    return d

stato = kv(leggi("stato-fonti.txt"))
LIVELLI = [(15, "Critico"), (10, "Alto"), (5, "Medio"), (1, "Basso")]
def livello(r):
    return next(n for s, n in LIVELLI if r >= s)

rischi = []   # ogni voce: dict
def aggiungi(categoria, descrizione, fonti, impatto, prob, contromisura, rif=""):
    impatto = max(1, min(5, int(impatto))); prob = max(1, min(5, int(prob)))
    r = impatto * prob
    rischi.append(dict(categoria=categoria, descrizione=descrizione.strip(), fonti=fonti,
                       impatto=impatto, probabilita=prob, rischio=r, livello=livello(r),
                       contromisura=contromisura.strip(), rif=rif))

# ---------------------------------------------------------------- rete
fw = kv(leggi("firewall.txt")).get("FIREWALL", "assente")
SERV_IMPATTO = {21: (5, "FTP (credenziali in chiaro)"), 23: (5, "Telnet (credenziali in chiaro)"),
    69: (5, "TFTP"), 111: (4, "rpcbind"), 135: (4, "RPC"), 139: (5, "NetBIOS/SMB"), 445: (5, "SMB"),
    161: (4, "SNMP"), 512: (5, "rexec"), 513: (5, "rlogin"), 514: (5, "rsh/syslog"),
    2049: (4, "NFS"), 3306: (4, "MySQL/MariaDB"), 5432: (4, "PostgreSQL"), 6379: (5, "Redis"),
    27017: (5, "MongoDB"), 9200: (5, "Elasticsearch"), 11211: (4, "Memcached"), 5900: (5, "VNC"),
    3389: (4, "RDP"), 22: (3, "SSH"), 80: (3, "HTTP"), 443: (2, "HTTPS"), 8080: (3, "HTTP alternativo"),
    25: (3, "SMTP"), 53: (3, "DNS"), 631: (2, "CUPS (stampa)")}
nmap_vers = {}
for r in leggi("nmap-localhost.txt").splitlines():
    m = re.match(r"^(\d+)/(tcp|udp)\s+open\s+(\S+)\s*(.*)$", r)
    if m:
        nmap_vers[(int(m.group(1)), m.group(2))] = (m.group(3), m.group(4).strip())
esposti_proc = set(); visti = set()
for r in leggi("ss-ascolto.txt").splitlines():
    c = r.split()
    if len(c) < 5:
        continue
    proto = "udp" if c[0].startswith("udp") else "tcp"
    loc = c[4]
    m = re.match(r"^(.*):(\d+)$", loc)
    if not m:
        continue
    ind, porta = m.group(1).strip("[]"), int(m.group(2))
    ind = ind.split("%")[0]
    if ind.startswith("127.") or ind in ("::1", "localhost"):
        continue                                   # solo locale: non esposto
    pm = re.search(r'\(\("([^"]+)"', r); proc = pm.group(1) if pm else "?"
    if (porta, proto, proc) in visti:
        continue
    visti.add((porta, proto, proc)); esposti_proc.add(proc.lower())
    imp, nome = SERV_IMPATTO.get(porta, (3, "servizio"))
    if proto == "udp" and porta not in SERV_IMPATTO:
        imp = 2
    tutte = ind in ("0.0.0.0", "*", "::", "")
    prob = 4 if tutte else 3
    if fw != "assente":
        prob -= 1
    sv = nmap_vers.get((porta, proto))
    fonti = "ss" + (" + Nmap" if sv else "")
    det = f" - {sv[0]} {sv[1]}".rstrip() if sv else ""
    aggiungi("Rete", f"Porta {porta}/{proto} in ascolto su {ind or '*'} ({nome}, processo {proc}){det}",
             fonti, imp, prob,
             "Disattivare il servizio se non serve; altrimenti limitarlo all'interfaccia necessaria "
             "e filtrarlo con il firewall" + (" (es. ufw/firewalld)" if fw == "assente" else ""))
if fw == "assente" and visti:
    aggiungi("Rete", "Nessun firewall attivo con criterio di blocco in ingresso", "Script (ufw/firewalld/nft/iptables)",
             4, 3, "Attivare un firewall con policy di default 'deny' in ingresso e aprire solo le porte necessarie")

# ---------------------------------------------------------------- vulnerabilità (OVAL)
SEV = {"critical": 5, "high": 4, "important": 4, "medium": 3, "moderate": 3, "low": 2, "negligible": 1, "none": 1}
ALIAS = {"sshd": "openssh", "nginx": "nginx", "apache2": "apache", "httpd": "httpd", "mysqld": "mysql",
         "mariadbd": "mariadb", "postgres": "postgresql", "named": "bind", "smbd": "samba",
         "cupsd": "cups", "dnsmasq": "dnsmasq", "exim4": "exim", "master": "postfix", "vsftpd": "vsftpd"}
chiavi_esposte = {ALIAS.get(p, p) for p in esposti_proc}
oval_tot = 0
xmlres = os.path.join(RAW, "oval-results.xml")
if os.path.exists(xmlres):
    defs, veri = {}, set()
    try:
        for ev, el in ET.iterparse(xmlres, events=("end",)):
            tag = el.tag.rsplit("}", 1)[-1]
            if tag == "definition" and el.get("class") in ("patch", "vulnerability"):
                t = s = ""
                for c in el.iter():
                    ct = c.tag.rsplit("}", 1)[-1]
                    if ct == "title" and not t: t = (c.text or "").strip()
                    if ct == "severity" and not s: s = (c.text or "").strip()
                if not s:
                    m = re.search(r"\((Critical|Important|Moderate|Low)\)", t); s = m.group(1) if m else ""
                defs[el.get("id")] = (t, s); el.clear()
            elif tag == "definition" and el.get("result") == "true":
                veri.add(el.get("definition_id"))
    except ET.ParseError:
        pass
    for d in sorted(veri):
        t, s = defs.get(d, (d, ""))
        imp = SEV.get(s.lower(), 3)
        esposta = any(k and k in t.lower() for k in chiavi_esposte)
        prob = 4 if esposta else 3
        oval_tot += 1
        aggiungi("Vulnerabilità", t + (f" [gravità: {s}]" if s else "") +
                 (" - riguarda un servizio esposto in rete" if esposta else ""),
                 "OpenSCAP/OVAL", imp, prob, f"Applicare gli aggiornamenti di sicurezza: {E['A_CMD_AGG']}", d)

# ---------------------------------------------------------------- aggiornamenti in sospeso
agg = kv(leggi("aggiornamenti.txt"))
tot = int(agg.get("TOTALE", "0") or 0) if agg.get("TOTALE", "0").isdigit() else 0
sec = agg.get("SICUREZZA", "n/d")
if sec.isdigit() and int(sec) > 0:
    conf = " (coerente con OVAL)" if oval_tot else ""
    aggiungi("Vulnerabilità", f"{sec} aggiornament{'o' if sec == '1' else 'i'} di sicurezza non applicat{'o' if sec == '1' else 'i'}{conf}",
             "Gestore pacchetti" + (" + OVAL" if oval_tot else ""), 4, 4 if oval_tot else 3,
             f"Applicare gli aggiornamenti: {E['A_CMD_AGG']}")
altri = tot - (int(sec) if sec.isdigit() else 0)
if altri > 0:
    aggiungi("Manutenzione", f"{altri} aggiornament{'o' if altri == 1 else 'i'}{' (sicurezza non distinguibile)' if not sec.isdigit() else ''} in sospeso",
             "Gestore pacchetti", 3 if not sec.isdigit() else 2, 3 if not sec.isdigit() else 2,
             f"Pianificare l'aggiornamento periodico del sistema: {E['A_CMD_AGG']}")

# ---------------------------------------------------------------- Lynis
CAT_IMPATTO = {"AUTH": 4, "SSH": 4, "FIRE": 4, "INSE": 4, "DBS": 4, "NETW": 3, "PKGS": 3, "KRNL": 3,
    "FILE": 3, "BOOT": 3, "MALW": 3, "HTTP": 3, "PHP": 3, "CRYP": 3, "CONT": 3, "FINT": 3, "MAIL": 2,
    "ACCT": 2, "LOGG": 2, "TIME": 2, "HRDN": 2, "TOOL": 2, "USB": 2, "STRG": 2, "NAME": 2, "SCHD": 2,
    "PROC": 2, "SHLL": 2, "SQD": 2, "BANN": 1, "DEB": 1, "LDAP": 3, "NFS": 3, "SNMP": 3, "RBAC": 2}
lyn = leggi("lynis-report.dat")
hidx = kv(lyn).get("hardening_index", "n/d")
for r in lyn.splitlines():
    m = re.match(r"^(warning|suggestion)\[\]=(.*)$", r)
    if not m:
        continue
    parti = (m.group(2).split("|") + ["", "", "", ""])[:4]
    tid, testo, dett, sol = (p.strip() for p in parti)
    cat = tid.split("-")[0]
    imp = CAT_IMPATTO.get(cat, 2)
    warning = m.group(1) == "warning"
    if warning:
        imp = max(imp, 3)
    prob = 4 if warning else 2
    descr = testo + (f" ({dett})" if dett and dett != "-" else "")
    contr = sol if sol and sol not in ("-", "text:") else f"Vedi https://cisofy.com/lynis/controls/{tid}/"
    contr = re.sub(r"^text:", "", contr)
    aggiungi("Configurazione", descr, f"Lynis ({tid}, {'warning' if warning else 'suggerimento'})",
             imp, prob, contr, tid)

# ---------------------------------------------------------------- rootkit e malware
rk = leggi("rkhunter.log")
rk_warn = [re.sub(r"^\[[\d:]+\]\s*Warning:\s*", "", l).strip() for l in rk.splitlines() if "Warning:" in l]
chk = [l.strip() for l in leggi("chkrootkit.txt").splitlines() if "INFECTED" in l]
for l in chk:
    nome = re.sub(r"^Checking `?([^'`.]+).*$", r"\1", l).strip().lower()
    confermato = any(nome and nome in w.lower() for w in rk_warn)
    aggiungi("Rootkit", l, "chkrootkit" + (" + rkhunter" if confermato else ""), 5, 4 if confermato else 2,
             "Verificare manualmente (chkrootkit produce falsi positivi); se confermato isolare la macchina "
             "e reinstallarla da fonte affidabile")
for w in rk_warn:
    if "root" in w.lower() and "ssh" in w.lower():
        imp, prob = 4, 3
    elif any(k in w.lower() for k in ("rootkit", "hidden", "suspicious", "backdoor")):
        imp, prob = 5, 2
    else:
        imp, prob = 3, 2
    aggiungi("Rootkit/integrità", w, "rkhunter", imp, prob,
             "Analizzare la segnalazione nel log /var/log/rkhunter.log; se legittima aggiornare la baseline "
             "con 'rkhunter --propupd'")
for l in leggi("clamav.txt").splitlines():
    if l.rstrip().endswith("FOUND"):
        aggiungi("Malware", l.strip(), "ClamAV", 5, 4,
                 "Mettere in quarantena o rimuovere il file, individuare come è arrivato sul sistema")

rischi.sort(key=lambda x: (-x["rischio"], -x["impatto"], x["categoria"]))
for i, x in enumerate(rischi, 1):
    x["n"] = i
conteggi = {n: sum(1 for x in rischi if x["livello"] == n) for _, n in LIVELLI}
clam_inf = next((l.split(":", 1)[1].strip() for l in leggi("clamav.txt").splitlines() if l.startswith("Infected files")), "n/d")

# ---------------------------------------------------------------- CSV
with open(os.path.join(OUT, "rischi.csv"), "w", newline="", encoding="utf-8") as f:
    w = csv.writer(f, delimiter=";")
    w.writerow(["N", "Categoria", "Rilevazione", "Fonti", "Impatto", "Probabilità", "Rischio", "Livello", "Contromisura", "Riferimento"])
    for x in rischi:
        w.writerow([x["n"], x["categoria"], x["descrizione"], x["fonti"], x["impatto"], x["probabilita"],
                    x["rischio"], x["livello"], x["contromisura"], x["rif"]])

# ---------------------------------------------------------------- tabella a schermo
def taglia(s, n):
    return s if len(s) <= n else s[: n - 1] + "…"
COL = {"Critico": "\033[1;37;41m", "Alto": "\033[1;31m", "Medio": "\033[1;33m", "Basso": "\033[0;32m"}
print("\n  Riepilogo: " + "  ".join(f"{COL[n]}{n}: {conteggi[n]}\033[0m" for _, n in LIVELLI) +
      f"   |  Lynis hardening index: {hidx}/100")
print(f"\n  {'#':>3}  {'Livello':<8} {'R':>2} = {'I'} x {'P'}  {'Categoria':<16} Rilevazione")
print("  " + "-" * 110)
for x in rischi[:25]:
    print(f"  {x['n']:>3}  {COL[x['livello']]}{x['livello']:<8}\033[0m {x['rischio']:>2} = {x['impatto']} x "
          f"{x['probabilita']}  {taglia(x['categoria'], 16):<16} {taglia(x['descrizione'], 70)}")
if len(rischi) > 25:
    print(f"  ... altre {len(rischi) - 25} righe nel report e in rischi.csv")

# ---------------------------------------------------------------- contenuto del report (comune a md e docx)
info = [("Nome host", E["A_HOST"]), ("Sistema operativo", E["A_OS"]), ("Kernel", E["A_KERNEL"]),
        ("Indirizzi IP", E["A_IP"].strip()), ("Data assessment", E["A_DATA"]), ("Eseguito da", E["A_UTENTE"]),
        ("Gestore pacchetti", E["A_PM"]), ("Versione AO-LRAT", E["A_VER"])]
riep = [("Rischi critici", str(conteggi["Critico"])), ("Rischi alti", str(conteggi["Alto"])),
        ("Rischi medi", str(conteggi["Medio"])), ("Rischi bassi", str(conteggi["Basso"])),
        ("Totale rilevazioni", str(len(rischi))), ("Lynis hardening index", f"{hidx}/100"),
        ("Vulnerabilità OVAL", str(oval_tot)), ("Aggiornamenti in sospeso (di cui sicurezza)", f"{tot} ({sec})"),
        ("Firewall", fw), ("File infetti (ClamAV)", clam_inf)]
NOMI_FONTI = {"lynis": "Lynis", "oval": "OpenSCAP / OVAL", "aggiornamenti": "Gestore pacchetti",
              "ss": "ss (socket in ascolto)", "nmap": "Nmap", "firewall": "Controllo firewall",
              "chkrootkit": "chkrootkit", "rkhunter": "rkhunter", "clamav": "ClamAV"}
fonti_tab = [(NOMI_FONTI.get(k, k), v) for k, v in sorted(stato.items())]
metodo = ("Ogni rilevazione riceve un IMPATTO (1-5: danno se la minaccia si concretizza) e una "
          "PROBABILITÀ (1-5: facilità con cui può accadere). RISCHIO = IMPATTO x PROBABILITÀ (1-25). "
          "Livelli: 1-4 Basso, 5-9 Medio, 10-14 Alto, 15-25 Critico. I criteri di assegnazione sono "
          "descritti nel README del progetto. Le rilevazioni confermate da più fonti ricevono una "
          "probabilità maggiore.")
limiti = ("Valutazione automatica: i valori di impatto e probabilità sono stime basate su regole fisse e "
          "vanno validati da un analista in base al contesto (ruolo della macchina, dati trattati, rete). "
          "La scansione Nmap è eseguita dall'interno (localhost); per la vista di un attaccante serve una "
          "scansione da un'altra macchina. Gli strumenti di audit installati modificano la macchina analizzata.")

# ---------------------------------------------------------------- report.md
def md_tab(intest, righe):
    out = ["| " + " | ".join(intest) + " |", "|" + "---|" * len(intest)]
    for r in righe:
        out.append("| " + " | ".join(str(c).replace("|", "\\|").replace("\n", " ") for c in r) + " |")
    return "\n".join(out)
INT = ["#", "Categoria", "Rilevazione", "Fonti", "I", "P", "R", "Livello", "Contromisura"]
righe_r = [[x["n"], x["categoria"], x["descrizione"], x["fonti"], x["impatto"], x["probabilita"],
            x["rischio"], x["livello"], x["contromisura"]] for x in rischi]
md = [f"# Risk assessment - {E['A_HOST']}", "", f"*{E['A_DATA']}*", "", "## Dati della macchina", "",
      md_tab(["Voce", "Valore"], info), "", "## Riepilogo", "", md_tab(["Indicatore", "Valore"], riep), "",
      "## Metodo", "", metodo, "", "## Tabella dei rischi (rischio = impatto x probabilità)", "",
      md_tab(INT, righe_r) if rischi else "Nessuna rilevazione.", "", "## Fonti utilizzate", "",
      md_tab(["Fonte", "Stato"], fonti_tab), "", "## Limiti", "", limiti, ""]
with open(os.path.join(OUT, "report.md"), "w", encoding="utf-8") as f:
    f.write("\n".join(md))

# ---------------------------------------------------------------- report .docx (OOXML minimo, solo libreria standard)
CTRL = re.compile(r"[\x00-\x08\x0b\x0c\x0e-\x1f\x1b]|\[[0-9;]*m")
def t(s):
    return escape(CTRL.sub("", str(s)))
FILL = {"Critico": ("C00000", "FFFFFF"), "Alto": ("F4B183", "000000"), "Medio": ("FFE699", "000000"), "Basso": ("C6EFCE", "000000")}
def run(s, b=False, col=None, sz=None):
    rp = ("<w:b/>" if b else "") + (f'<w:color w:val="{col}"/>' if col else "") + (f'<w:sz w:val="{sz}"/>' if sz else "")
    return f'<w:r>{"<w:rPr>" + rp + "</w:rPr>" if rp else ""}<w:t xml:space="preserve">{t(s)}</w:t></w:r>'
def par(s, stile=None, b=False):
    ps = f'<w:pPr><w:pStyle w:val="{stile}"/></w:pPr>' if stile else ""
    return f"<w:p>{ps}{run(s, b)}</w:p>"
def tab(intest, righe, larg, colora_col=None):
    tot = sum(larg); W = 14570
    cols = [int(W * l / tot) for l in larg]
    x = ['<w:tbl><w:tblPr><w:tblW w:w="5000" w:type="pct"/><w:tblBorders>' +
         "".join(f'<w:{b} w:val="single" w:sz="4" w:space="0" w:color="A6A6A6"/>' for b in
                 ("top", "left", "bottom", "right", "insideH", "insideV")) +
         '</w:tblBorders><w:tblCellMar><w:left w:w="70" w:type="dxa"/><w:right w:w="70" w:type="dxa"/></w:tblCellMar>'
         '</w:tblPr><w:tblGrid>' + "".join(f'<w:gridCol w:w="{c}"/>' for c in cols) + "</w:tblGrid>"]
    def cella(s, w, fill=None, fg=None, b=False):
        sh = f'<w:shd w:val="clear" w:color="auto" w:fill="{fill}"/>' if fill else ""
        return (f'<w:tc><w:tcPr><w:tcW w:w="{w}" w:type="dxa"/>{sh}</w:tcPr>'
                f'<w:p><w:pPr><w:spacing w:before="20" w:after="20"/></w:pPr>{run(s, b, fg, 18)}</w:p></w:tc>')
    x.append('<w:tr><w:trPr><w:tblHeader/></w:trPr>' + "".join(cella(h, c, "1F3864", "FFFFFF", True) for h, c in zip(intest, cols)) + "</w:tr>")
    for r in righe:
        celle = []
        for i, (v, c) in enumerate(zip(r, cols)):
            if colora_col is not None and i == colora_col and v in FILL:
                celle.append(cella(v, c, FILL[v][0], FILL[v][1], True))
            else:
                celle.append(cella(v, c))
        x.append("<w:tr><w:trPr><w:cantSplit/></w:trPr>" + "".join(celle) + "</w:tr>")
    x.append("</w:tbl>")
    return "".join(x) + "<w:p/>"

corpo = [par(f"Risk assessment - {E['A_HOST']}", "Title"),
         par(f"Report generato automaticamente da AO-LRAT {E['A_VER']} il {E['A_DATA']}"),
         par("Dati della macchina", "Heading1"), tab(["Voce", "Valore"], info, [1, 3]),
         par("Riepilogo", "Heading1"), tab(["Indicatore", "Valore"], riep, [2, 2]),
         par("Metodo di valutazione", "Heading1"), par(metodo),
         tab(["Livello", "Rischio (I x P)"], [["Critico", "15 - 25"], ["Alto", "10 - 14"], ["Medio", "5 - 9"], ["Basso", "1 - 4"]], [1, 1], 0),
         par("Tabella dei rischi (rischio = impatto x probabilità)", "Heading1")]
if rischi:
    corpo.append(tab(INT, righe_r, [0.4, 1.3, 5, 2, 0.4, 0.4, 0.5, 0.9, 4], 7))
else:
    corpo.append(par("Nessuna rilevazione."))
corpo += [par("Fonti utilizzate", "Heading1"), tab(["Fonte", "Stato"], fonti_tab, [1, 3]),
          par("Limiti della valutazione", "Heading1"), par(limiti),
          par("File allegati", "Heading1"),
          par("Gli output originali di ogni strumento sono nella cartella output-grezzi; la tabella dei "
              "rischi è disponibile anche in rischi.csv (apribile con Excel) e, se eseguito OVAL, il "
              "dettaglio delle vulnerabilità è in oval-report.html.")]
documento = ('<?xml version="1.0" encoding="UTF-8" standalone="yes"?>'
    '<w:document xmlns:w="http://schemas.openxmlformats.org/wordprocessingml/2006/main"><w:body>' + "".join(corpo) +
    '<w:sectPr><w:pgSz w:w="16838" w:h="11906" w:orient="landscape"/>'
    '<w:pgMar w:top="1134" w:right="1134" w:bottom="1134" w:left="1134" w:header="567" w:footer="567" w:gutter="0"/>'
    '</w:sectPr></w:body></w:document>')
stili = ('<?xml version="1.0" encoding="UTF-8" standalone="yes"?>'
    '<w:styles xmlns:w="http://schemas.openxmlformats.org/wordprocessingml/2006/main">'
    '<w:docDefaults><w:rPrDefault><w:rPr><w:rFonts w:ascii="Calibri" w:hAnsi="Calibri" w:cs="Calibri"/>'
    '<w:sz w:val="20"/><w:lang w:val="it-IT"/></w:rPr></w:rPrDefault>'
    '<w:pPrDefault><w:pPr><w:spacing w:after="80"/></w:pPr></w:pPrDefault></w:docDefaults>'
    '<w:style w:type="paragraph" w:default="1" w:styleId="Normal"><w:name w:val="Normal"/></w:style>'
    '<w:style w:type="paragraph" w:styleId="Title"><w:name w:val="Title"/><w:basedOn w:val="Normal"/>'
    '<w:pPr><w:spacing w:after="120"/></w:pPr><w:rPr><w:b/><w:color w:val="1F3864"/><w:sz w:val="40"/></w:rPr></w:style>'
    '<w:style w:type="paragraph" w:styleId="Heading1"><w:name w:val="heading 1"/><w:basedOn w:val="Normal"/>'
    '<w:pPr><w:keepNext/><w:spacing w:before="240" w:after="80"/><w:outlineLvl w:val="0"/></w:pPr>'
    '<w:rPr><w:b/><w:color w:val="1F3864"/><w:sz w:val="28"/></w:rPr></w:style></w:styles>')
parti = {
    "[Content_Types].xml": '<?xml version="1.0" encoding="UTF-8" standalone="yes"?>'
        '<Types xmlns="http://schemas.openxmlformats.org/package/2006/content-types">'
        '<Default Extension="rels" ContentType="application/vnd.openxmlformats-package.relationships+xml"/>'
        '<Default Extension="xml" ContentType="application/xml"/>'
        '<Override PartName="/word/document.xml" ContentType="application/vnd.openxmlformats-officedocument.wordprocessingml.document.main+xml"/>'
        '<Override PartName="/word/styles.xml" ContentType="application/vnd.openxmlformats-officedocument.wordprocessingml.styles+xml"/>'
        '</Types>',
    "_rels/.rels": '<?xml version="1.0" encoding="UTF-8" standalone="yes"?>'
        '<Relationships xmlns="http://schemas.openxmlformats.org/package/2006/relationships">'
        '<Relationship Id="rId1" Type="http://schemas.openxmlformats.org/officeDocument/2006/relationships/officeDocument" Target="word/document.xml"/>'
        '</Relationships>',
    "word/_rels/document.xml.rels": '<?xml version="1.0" encoding="UTF-8" standalone="yes"?>'
        '<Relationships xmlns="http://schemas.openxmlformats.org/package/2006/relationships">'
        '<Relationship Id="rId1" Type="http://schemas.openxmlformats.org/officeDocument/2006/relationships/styles" Target="styles.xml"/>'
        '</Relationships>',
    "word/document.xml": documento,
    "word/styles.xml": stili,
}
docx = os.path.join(OUT, E["A_NOMEFILE"] + ".docx")
with zipfile.ZipFile(docx, "w", zipfile.ZIP_DEFLATED) as z:
    for nome, contenuto in parti.items():
        z.writestr(nome, contenuto)
print(f"\n  Report Word: {docx}")
PY
fi

# =============================================================================
#  FASE 4 - PULIZIA (facoltativa) E RIEPILOGO
# =============================================================================
chown -R "$UTENTE:$(id -gn "$UTENTE" 2>/dev/null || echo "$UTENTE")" "$OUT" 2>/dev/null

if [[ $PULISCI -eq 1 ]]; then
    step "FASE 4 - Rimozione degli strumenti installati dallo script"
    if [[ -s "$AUDIT_DIR/pacchetti-aggiunti.txt" ]]; then
        echo "  Pacchetti: $(tr '\n' ' ' < "$AUDIT_DIR/pacchetti-aggiunti.txt")"
        # shellcheck disable=SC2046
        pkg_remove $(cat "$AUDIT_DIR/pacchetti-aggiunti.txt") && ok "Pacchetti rimossi" || warn "Rimozione parziale"
    fi
    [[ -f /etc/rkhunter.conf.orig ]] && mv -f /etc/rkhunter.conf.orig /etc/rkhunter.conf 2>/dev/null
    rm -rf "$AUDIT_DIR" && ok "Rimossa $AUDIT_DIR (Lynis, OVAL, elenchi pacchetti)"
fi

IP=$( (hostname -I 2>/dev/null || hostname -i) | tr ' ' '\n' | grep -E '^[0-9]+(\.[0-9]+){3}$' | grep -v '^10\.0\.2\.' | head -1)
IP="${IP:-<server>}"; UT_MSG="$UTENTE"
[[ $ANONIMO -eq 1 ]] && { IP="<server>"; UT_MSG="<utente>"; }
echo -e "\n${G}Fatto.${N} Risultati SUL SERVER in: ${OUT}"
ls -1 "$OUT"
echo
echo "Per averli sul tuo PC (Linux/macOS/Windows), dal PC e non dal server:"
echo "  scp -r ${UT_MSG}@${IP}:${OUT} ."
echo "Oppure lancia l'assessment direttamente dal PC:  bash AO-LRAT.sh --remoto ${UT_MSG}@${IP}"
