#!/usr/bin/env bash
# =============================================================================
#  AO-LRAT.sh  -  AO Linux Risk Assessment Tool
#
#  Integra piu' fonti (Lynis, OpenSCAP/OVAL, gestore pacchetti, ss + Nmap,
#  chkrootkit, rkhunter, ClamAV) e produce una tabella dei rischi calcolati
#  con lo schema  RISCHIO = IMPATTO x PROBABILITA'  (scale 1-5, rischio 1-25).
#
#  Avvio:  bash AO-LRAT.sh
#    La prima volta fa poche domande (configurazione guidata) e le salva in
#    ao-lrat.conf; dalle volte successive parte da solo: in locale si rilancia
#    con sudo, in modalita' remota entra nel server via SSH.
#
#  Opzioni principali:
#    --rapido / --completo     profilo della scansione (default: rapido)
#    --no-clamav               salta ClamAV (anche con --completo, che altrimenti lo include sempre)
#    --remoto <utente>@<server> [-p porta]   assessment di un altro computer via SSH
#    --locale                  assessment di questo computer
#    --configura               rifa' la configurazione guidata
#    --condividi / --no-condividi  offre/non offre il download del report dal browser
#    --etichetta NOME          nome della macchina in cartelle, file e report
#    --anonimo                 report senza nome host, IP e utente
#    --output /cartella        cartella dei risultati sul computer analizzato
#    --pulisci                 a fine assessment rimuove gli strumenti installati
#    --solo-installazione      installa gli strumenti e si ferma
#    --reinstalla              ripete l'installazione
#    --aggiorna                aggiorna la copia clonata (git pull)
#    --config FILE             usa un altro file di configurazione
#    --non-interattivo         nessuna domanda (automazioni; usato sul server remoto)
#    --versione, --help
#
#  Distribuzioni: Debian/Ubuntu (apt), RHEL/Rocky/Alma/CentOS/Fedora (dnf/yum),
#                 openSUSE/SLES (zypper), Arch (pacman), Alpine (apk, parziale)
#  Risultati: <output>/AO-LRAT-<nome>-<data>/  (report .html, .docx, rischi.csv)
#  Log:       /var/log/ao-lrat.log
# =============================================================================

set -uo pipefail
VERSIONE_SCRIPT="2.7"
REPO_URL="https://github.com/Leviathan1987/AO-LRAT"
INIZIO=$(date +%s)

G='\033[0;32m'; Y='\033[1;33m'; R='\033[0;31m'; B='\033[1;34m'; N='\033[0m'
step() { echo -e "\n${B}==> $*${N}"; }
ok()   { echo -e "${G}  [OK]${N} $*"; }
warn() { echo -e "${Y}  [!]${N}  $*"; }
fail() { echo -e "${R}  [ERRORE]${N} $*"; }

if (( BASH_VERSINFO[0] < 4 )); then echo "Serve bash 4 o superiore (trovata ${BASH_VERSION})."; exit 1; fi

# =============================================================================
#  OPZIONI (riga di comando) E CONFIGURAZIONE (ao-lrat.conf)
# =============================================================================
ARGS_ORIGINALI=("$@")
CLI_CLAMAV=""; SOLO_INST=0; REINST=0; CLI_PULISCI=""; CLI_OUT=""; REMOTO=""; CLI_PORTA=""
CLI_ETICHETTA=""; CLI_ANONIMO=""; CONF=""; CLI_LOCALE=0; CONFIGURA=0; NONINT=0
CLI_PROFILO=""; CLI_CONDIVIDI=""; AZIONE=""; PRELIM_FATTO=0
while [[ $# -gt 0 ]]; do
    case "$1" in
        --rapido)             CLI_PROFILO=rapido ;;
        --completo)           CLI_PROFILO=completo ;;
        --no-clamav)          CLI_CLAMAV=0 ;;
        --solo-installazione) SOLO_INST=1 ;;
        --reinstalla)         REINST=1 ;;
        --pulisci)            CLI_PULISCI=1 ;;
        --anonimo)            CLI_ANONIMO=1 ;;
        --condividi)          CLI_CONDIVIDI=si ;;
        --no-condividi)       CLI_CONDIVIDI=no ;;
        --etichetta)          CLI_ETICHETTA="${2:-}"; shift ;;
        --output)             CLI_OUT="${2:-}"; shift ;;
        --config)             CONF="${2:-}"; shift ;;
        --configura)          CONFIGURA=1 ;;
        --locale)             CLI_LOCALE=1 ;;
        --non-interattivo)    NONINT=1 ;;
        --preliminare-fatto)  PRELIM_FATTO=1 ;;
        --remoto)             if [[ -n "${2:-}" && "${2}" != -* ]]; then REMOTO="$2"; shift; else REMOTO="DA_CONFIG"; fi ;;
        -p|--porta)           CLI_PORTA="${2:-}"; shift ;;
        --aggiorna)           AZIONE=aggiorna ;;
        --versione|--version) echo "AO-LRAT $VERSIONE_SCRIPT"; exit 0 ;;
        -h|--help)            sed -n '3,/^# ====/p' "${BASH_SOURCE[0]}" 2>/dev/null | sed '$d'; exit 0 ;;
        *) echo "Opzione sconosciuta: $1  (usa --help)"; exit 1 ;;
    esac
    shift
done
# percorso reale dello script (anche se lanciato tramite un collegamento simbolico)
SELF="$(readlink -f "${BASH_SOURCE[0]}" 2>/dev/null || echo "${BASH_SOURCE[0]}")"
DIR_SCRIPT="$(cd "$(dirname "$SELF")" 2>/dev/null && pwd)"
si() { [[ "${1,,}" =~ ^(1|si|sì|s|yes|y|true)$ ]]; }

# --- aggiornamento della copia clonata con git
if [[ "$AZIONE" == aggiorna ]]; then
    step "Aggiornamento di AO-LRAT in $DIR_SCRIPT"
    if [[ -d "$DIR_SCRIPT/.git" ]] && command -v git >/dev/null; then
        git -C "$DIR_SCRIPT" pull --ff-only && ok "Aggiornato: $(bash "$SELF" --versione)"
    else fail "Aggiornamento possibile solo per una copia ottenuta con git clone (e con git installato)."; exit 1; fi
    exit 0
fi

# --- lettura sicura di ao-lrat.conf: solo righe CHIAVE=valore con chiavi note (nessun codice eseguito)
CHIAVI="MODALITA SERVER_UTENTE SERVER_INDIRIZZO SERVER_PORTA CARTELLA_OUTPUT_SERVER CARTELLA_RISULTATI_PC ETICHETTA ANONIMO NO_CLAMAV PULISCI PROFILO CONDIVIDI CHIEDI_SEMPRE CHIAVE_SSH"
for k in $CHIAVI; do printf -v "CFG_$k" '%s' ""; done
[[ -z "$CONF" ]] && CONF="$DIR_SCRIPT/ao-lrat.conf"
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
if [[ $NONINT -eq 0 ]]; then     # sul server remoto non si leggono file locali: arrivano le opzioni
    if ! carica_conf && [[ "$CONF" != */ao-lrat.conf ]]; then echo "File di configurazione non trovato: $CONF"; exit 1; fi
fi

# --- configurazione guidata: alla prima esecuzione (o con --configura) chiede i dati principali,
#     li salva in ao-lrat.conf e prosegue. Dalle volte successive lo script parte senza domande.
chiedi() {   # chiedi VARIABILE "domanda" "default"
    local _risp; read -r -p "  $2${3:+ [$3]}: " _risp </dev/tty; printf -v "$1" '%s' "${_risp:-$3}"
}
chiedi_sn() {   # chiedi_sn VARIABILE "domanda" default(si|no)
    local _risp _def=$3 _sugg="s/N"; [[ $_def == si ]] && _sugg="S/n"
    read -r -p "  $2 [$_sugg]: " _risp </dev/tty; _risp="${_risp:-$_def}"
    if si "$_risp"; then printf -v "$1" si; else printf -v "$1" no; fi
}
# --- misura delle risorse (non serve root): usata dalla configurazione guidata e dal controllo preliminare
misura_risorse() {
    R_INTERNET=0
    if curl -fsI --max-time 10 https://github.com >/dev/null 2>&1 || wget -q --spider --timeout=10 https://github.com 2>/dev/null; then R_INTERNET=1; fi
    R_LIBERO=$(df -Pm /var 2>/dev/null | awk 'NR==2{print $4}'); R_LIBERO=${R_LIBERO:-0}
    R_RAM=$(awk '/^MemTotal:/{printf "%d", $2/1024}' /proc/meminfo 2>/dev/null); R_RAM=${AO_LRAT_TEST_RAM:-${R_RAM:-0}}
    R_CLAMDB=0; [[ -d /var/lib/clamav ]] && R_CLAMDB=1
}
# --- connessione SSH condivisa (una sola password per tutta la sessione) e misura remota delle risorse
CTRL="/tmp/ao-lrat-ssh-$$"
opzioni_ssh() {   # opzioni_ssh PORTA -> imposta SSHO e SCPO
    SSHO=(-p "$1" -o ConnectTimeout=10 -o ControlMaster=auto -o ControlPath="$CTRL" -o ControlPersist=300)
    SCPO=(-P "$1" -o ConnectTimeout=10 -o ControlMaster=auto -o ControlPath="$CTRL" -o ControlPersist=300)
}
errore_connessione() {
    fail "Connessione SSH a $1 non riuscita. Controlla, nell'ordine:"
    echo "    1) la macchina e' accesa e ha finito l'avvio"
    echo "    2) l'indirizzo e' giusto: sulla macchina 'ip -br a' (VirtualBox: scheda 'solo host', rete 192.168.56.x)"
    echo "    3) il server SSH e' attivo: sulla macchina 'systemctl is-active ssh' (altrimenti: sudo systemctl enable --now ssh)"
    echo "    4) il firewall lascia passare SSH: 'sudo ufw allow OpenSSH'"
    echo "    5) utente e password sono giusti (utente = nome di login sulla macchina, non l'indirizzo IP)"
}
# comando eseguito sul server senza privilegi: stampa "AOLRAT internet spazio_MB ram_MB db_clamav"
MISURA_REMOTA='i=0; (curl -fsI --max-time 10 https://github.com >/dev/null 2>&1 || wget -q --spider --timeout=10 https://github.com >/dev/null 2>&1) && i=1; l=$(df -Pm /var 2>/dev/null | awk '"'"'NR==2{print $4}'"'"'); r=$(awk '"'"'/^MemTotal:/{print int($2/1024)}'"'"' /proc/meminfo 2>/dev/null); c=0; [ -d /var/lib/clamav ] && c=1; echo AOLRAT $i ${l:-0} ${r:-0} $c'
misura_risorse_remote() {
    local dest="$CFG_SERVER_UTENTE@$CFG_SERVER_INDIRIZZO" riga
    opzioni_ssh "${CFG_SERVER_PORTA:-22}"
    riga=$(ssh "${SSHO[@]}" "$dest" "$MISURA_REMOTA" | grep '^AOLRAT ' | tail -1)
    if [[ -z "$riga" ]]; then errore_connessione "$dest"; return 1; fi
    read -r _ R_INTERNET R_LIBERO R_RAM R_CLAMDB <<< "$riga"
    R_RAM=${AO_LRAT_TEST_RAM:-$R_RAM}
}
configurazione_guidata() {
    echo
    echo "=================================================================="
    if si "${CFG_CHIEDI_SEMPRE:-no}"; then echo "  AO-LRAT - domande di avvio (Invio = conferma la risposta dell'ultima volta)"
    else echo "  AO-LRAT - configurazione guidata"; fi
    echo "  Le risposte vengono salvate in: $CONF"
    echo "  Invio = valore tra parentesi quadre. Per rifarla: --configura"
    echo "=================================================================="
    local m="" d=1
    [[ "${CFG_MODALITA:-}" == remoto ]] && d=2
    echo "  Quale computer vuoi analizzare?"
    echo "    1) QUESTO computer ($(hostname)), quello su cui stai scrivendo"
    echo "       -> scegli 1 se hai lanciato lo script dentro il server/la VM da analizzare"
    echo "    2) un ALTRO computer, raggiunto via SSH da qui"
    echo "       -> scegli 2 se lo hai lanciato dal tuo PC per analizzare un server a distanza"
    chiedi m "Scrivi 1 o 2 e premi Invio (solo Invio = $d)" "$d"
    [[ $m == 1 || $m == 2 ]] || { echo "  Risposta non valida: scrivi 1 o 2."; exit 1; }
    if [[ $m == 2 ]]; then
        CFG_MODALITA="remoto"
        chiedi CFG_SERVER_UTENTE    "Utente SSH sul server (con sudo)" "$CFG_SERVER_UTENTE"
        chiedi CFG_SERVER_INDIRIZZO "Indirizzo IP o nome del server"    "$CFG_SERVER_INDIRIZZO"
        chiedi CFG_SERVER_PORTA     "Porta SSH"                         "${CFG_SERVER_PORTA:-22}"
        if [[ -z "$CFG_SERVER_UTENTE" || -z "$CFG_SERVER_INDIRIZZO" ]]; then
            echo "  Utente e indirizzo del server sono obbligatori: configurazione non salvata."; exit 1
        fi
    else
        CFG_MODALITA="locale"
    fi
    echo
    if [[ $CFG_MODALITA == locale ]]; then
        echo "  Controllo preliminare di questo computer (serve a scegliere profilo e ClamAV):"
        misura_risorse
    else
        echo "  Controllo preliminare del server $CFG_SERVER_INDIRIZZO (serve a scegliere profilo e ClamAV)."
        echo "  Connessione via SSH: viene chiesta la password di $CFG_SERVER_UTENTE (una sola volta per tutto l'assessment)."
        misura_risorse_remote || exit 1
    fi
    local nc_def="${CFG_NO_CLAMAV:-no}" serve=400
    [[ $R_CLAMDB -eq 0 ]] && serve=1500
    if [[ $R_INTERNET -eq 1 ]]; then ok "Internet: raggiungibile"
    else warn "Internet non raggiungibile: senza rete non si possono installare gli strumenti mancanti (VirtualBox: scheda NAT)"; fi
    if (( R_LIBERO < 400 )); then
        warn "Spazio libero in /var: ${R_LIBERO} MB, insufficiente anche senza ClamAV (ne servono circa 400): libera spazio prima di avviare"
    elif (( R_LIBERO < serve )); then
        warn "Spazio libero in /var: ${R_LIBERO} MB: non basta per le firme ClamAV (~1500 MB) -> profilo rapido senza ClamAV, oppure liberare spazio"
        nc_def=si
    else ok "Spazio libero in /var: ${R_LIBERO} MB"; fi
    if (( R_RAM > 0 && R_RAM < 1800 )); then
        warn "Memoria: ${R_RAM} MB: ClamAV ne usa circa 1 GB e sara' lento -> con il profilo rapido e' consigliato saltarlo"
        nc_def=si
    else ok "Memoria: ${R_RAM} MB"; fi
    if (( R_RAM >= 1800 && R_LIBERO >= serve )); then
        echo "  -> Risorse sufficienti per entrambi i profili."
    else
        echo "  -> Con il profilo completo ClamAV viene usato comunque (la scansione richiedera' piu' tempo);"
        echo "     con il rapido la domanda su ClamAV propone gia' di saltarlo."
    fi
    CFG_NO_CLAMAV="$nc_def"; PRELIM_FATTO=1
    echo
    echo "  Altre impostazioni (Invio = valore tra parentesi quadre):"
    local p pd=1; [[ "${CFG_PROFILO:-}" == completo ]] && pd=2
    echo "  Profilo di scansione:"
    echo "    1) rapido   (5-15 min): Nmap sulle 1000 porte piu' usate, ClamAV solo sulle cartelle"
    echo "                dove di solito finisce il malware (/home /root /tmp /var/tmp /dev/shm)."
    echo "                Adatto per una prima valutazione o per ripetere l'assessment spesso."
    echo "    2) completo (20-45 min): Nmap su tutte le 65535 porte, ClamAV anche su /etc /opt /srv"
    echo "                /usr/local. Adatto per la valutazione finale o un server in produzione."
    chiedi p "Profilo: 1 rapido, 2 completo" "$pd"
    [[ $p == 2 ]] && CFG_PROFILO="completo" || CFG_PROFILO="rapido"
    if [[ $CFG_MODALITA == remoto ]]; then
        chiedi CFG_CARTELLA_RISULTATI_PC "Cartella su questo PC per i risultati (Invio = predefinita)" "$CFG_CARTELLA_RISULTATI_PC"
    else
        chiedi CFG_CARTELLA_OUTPUT_SERVER "Cartella per i risultati (Invio = home dell'utente)" "$CFG_CARTELLA_OUTPUT_SERVER"
    fi
    chiedi    CFG_ETICHETTA "Nome della macchina nel report (Invio = nome host)" "$CFG_ETICHETTA"
    chiedi_sn CFG_ANONIMO   "Report anonimo (senza nome host, IP e utente)?"     "${CFG_ANONIMO:-no}"
    if [[ $CFG_PROFILO == completo ]]; then
        CFG_NO_CLAMAV=no; ok "Profilo completo: ClamAV incluso (firme complete, scansione estesa)"
    else
        chiedi_sn CFG_NO_CLAMAV "Saltare del tutto ClamAV?"                       "${CFG_NO_CLAMAV:-no}"
    fi
    chiedi_sn CFG_PULISCI   "Rimuovere gli strumenti installati a fine assessment?" "${CFG_PULISCI:-no}"
    if [[ $CFG_MODALITA == locale ]]; then
        local c cd=si; [[ "${CFG_CONDIVIDI:-}" == no ]] && cd=no
        chiedi_sn c "A fine analisi offrire il download del report dal browser?" "$cd"
        [[ $c == si ]] && CFG_CONDIVIDI="chiedi" || CFG_CONDIVIDI="no"
    else
        CFG_CONDIVIDI="${CFG_CONDIVIDI:-chiedi}"
    fi
    chiedi_sn CFG_CHIEDI_SEMPRE "Fare queste domande a ogni avvio? (n = le prossime volte parte subito)" "${CFG_CHIEDI_SEMPRE:-si}"
    ( umask 077
      cat > "$CONF" <<EOF
# ao-lrat.conf - creato dalla configurazione guidata il $(date '+%d/%m/%Y %H:%M')
# Modificabile a mano (vedi ao-lrat.conf.example) o rifacendo: bash AO-LRAT.sh --configura
# Escluso da git: i dati inseriti qui non finiscono nel repository.
MODALITA=$CFG_MODALITA
SERVER_UTENTE=$CFG_SERVER_UTENTE
SERVER_INDIRIZZO=$CFG_SERVER_INDIRIZZO
SERVER_PORTA=$CFG_SERVER_PORTA
PROFILO=$CFG_PROFILO
CARTELLA_OUTPUT_SERVER=$CFG_CARTELLA_OUTPUT_SERVER
CARTELLA_RISULTATI_PC=$CFG_CARTELLA_RISULTATI_PC
ETICHETTA=$CFG_ETICHETTA
ANONIMO=$CFG_ANONIMO
NO_CLAMAV=$CFG_NO_CLAMAV
PULISCI=$CFG_PULISCI
CHIEDI_SEMPRE=$CFG_CHIEDI_SEMPRE
CHIAVE_SSH=$CFG_CHIAVE_SSH
CONDIVIDI=$CFG_CONDIVIDI
EOF
    ) || { echo "  Impossibile scrivere $CONF (permessi?)"; exit 1; }
    [[ -n "${SUDO_USER:-}" ]] && chown "$SUDO_USER" "$CONF" 2>/dev/null
    if si "$CFG_CHIEDI_SEMPRE"; then echo -e "\n  ${G}Configurazione salvata.${N} A ogni avvio le domande ripartiranno con queste risposte."
    else echo -e "\n  ${G}Configurazione salvata.${N} Le prossime volte basta lanciare lo script, senza domande."; fi
}
INTERATTIVO=0; [[ $NONINT -eq 0 && -t 0 && -t 1 && -r /dev/tty ]] && INTERATTIVO=1
if [[ $CONFIGURA -eq 1 ]] || { [[ $INTERATTIVO -eq 1 && -z "$REMOTO" && $CLI_LOCALE -eq 0 && $SOLO_INST -eq 0 ]] && { [[ ! -f "$CONF" ]] || si "$CFG_CHIEDI_SEMPRE"; }; }; then
    [[ $INTERATTIVO -eq 1 ]] || { echo "La configurazione guidata richiede un terminale interattivo."; exit 1; }
    configurazione_guidata
fi

# --- valori effettivi: riga di comando > ao-lrat.conf > default
PROFILO="${CLI_PROFILO:-${CFG_PROFILO:-rapido}}"; [[ $PROFILO == completo ]] || PROFILO=rapido
DO_CLAMAV=1   # profilo completo: ClamAV sempre incluso, salvo --no-clamav esplicito da riga di comando
if [[ "$CLI_CLAMAV" == 0 ]]; then DO_CLAMAV=0
elif [[ $PROFILO == rapido ]] && si "$CFG_NO_CLAMAV"; then DO_CLAMAV=0; fi
PULISCI=0;    { [[ "$CLI_PULISCI" == 1 ]] || si "$CFG_PULISCI"; } && PULISCI=1
ANONIMO=0;    { [[ "$CLI_ANONIMO" == 1 ]] || si "$CFG_ANONIMO"; } && ANONIMO=1
CONDIVIDI="${CLI_CONDIVIDI:-${CFG_CONDIVIDI:-chiedi}}"
ETICHETTA="${CLI_ETICHETTA:-$CFG_ETICHETTA}"
ETICHETTA="${ETICHETTA//[^A-Za-z0-9._-]/-}"                 # solo caratteri sicuri per nomi di file
PORTA="${CLI_PORTA:-${CFG_SERVER_PORTA:-22}}"
OUT_BASE="${CLI_OUT:-$CFG_CARTELLA_OUTPUT_SERVER}"
[[ -z "$REMOTO" && $CLI_LOCALE -eq 0 && "$CFG_MODALITA" == remoto ]] && REMOTO="DA_CONFIG"
if [[ -f "$CONF" && $NONINT -eq 0 ]]; then
    if [[ -n "$REMOTO" ]]; then echo -e "${B}AO-LRAT $VERSIONE_SCRIPT${N}: assessment REMOTO, profilo $PROFILO (configurazione: $CONF)"
    else echo -e "${B}AO-LRAT $VERSIONE_SCRIPT${N}: assessment di QUESTO computer, profilo $PROFILO (configurazione: $CONF)"; fi
fi

# =============================================================================
#  MODALITA' REMOTA: si esegue sul PC dell'operatore, entra nel server via SSH
# =============================================================================
sha256_di() {   # hash SHA-256 di un file, con lo strumento disponibile (Linux, macOS)
    if command -v sha256sum >/dev/null; then sha256sum "$1" | awk '{print $1}'
    elif command -v shasum >/dev/null; then shasum -a 256 "$1" | awk '{print $1}'
    else openssl dgst -sha256 "$1" | awk '{print $NF}'; fi
}
if [[ -n "$REMOTO" ]]; then
    if [[ "$REMOTO" == DA_CONFIG ]]; then
        if [[ -z "$CFG_SERVER_UTENTE" || -z "$CFG_SERVER_INDIRIZZO" ]]; then
            fail "Indicare il server: --remoto <utente>@<server>, oppure rifare la configurazione con --configura"
            exit 1
        fi
        REMOTO="${CFG_SERVER_UTENTE}@${CFG_SERVER_INDIRIZZO}"
    fi
    [[ "$REMOTO" == *@* ]] || { fail "Formato: --remoto <utente>@<server>"; exit 1; }
    for c in ssh scp; do command -v $c >/dev/null || { fail "Serve '$c' sul PC locale."; exit 1; }; done
    # opzioni da trasmettere allo script sul server (il file di configurazione resta sul PC)
    OPZ=(--non-interattivo --locale "--$PROFILO")
    [[ $DO_CLAMAV -eq 0 ]] && OPZ+=(--no-clamav)
    [[ $PULISCI -eq 1 ]]   && OPZ+=(--pulisci)
    [[ $ANONIMO -eq 1 ]]   && OPZ+=(--anonimo)
    [[ $SOLO_INST -eq 1 ]] && OPZ+=(--solo-installazione)
    [[ $REINST -eq 1 ]]    && OPZ+=(--reinstalla)
    [[ -n "$ETICHETTA" ]]  && OPZ+=(--etichetta "$ETICHETTA")
    [[ $PRELIM_FATTO -eq 1 ]] && OPZ+=(--preliminare-fatto)
    if [[ -n "$OUT_BASE" ]]; then DEST_SRV=$(printf '%q' "$OUT_BASE"); else DEST_SRV='$HOME/AO-LRAT-risultati'; fi
    LOCALE="$CFG_CARTELLA_RISULTATI_PC"
    if [[ -z "$LOCALE" ]]; then
        if [[ -d "$DIR_SCRIPT/.git" ]]; then LOCALE="$DIR_SCRIPT/risultati"; else LOCALE="$HOME/AO-LRAT-risultati"; fi
    fi
    HASH=$(sha256_di "$SELF")
    # una sola connessione SSH riutilizzata: la password viene chiesta una volta
    opzioni_ssh "$PORTA"
    chiudi_ssh() { ssh "${SSHO[@]}" -O exit "$REMOTO" 2>/dev/null; }
    step "[1/4] Connessione al server (porta $PORTA)"
    ssh "${SSHO[@]}" "$REMOTO" true || { errore_connessione "$REMOTO"; exit 1; }
    ok "Connesso"
    step "[2/4] Copia dello script e verifica di integrita' (SHA-256)"
    scp -q "${SCPO[@]}" "$SELF" "$REMOTO:/tmp/AO-LRAT.sh" || { fail "Copia non riuscita."; chiudi_ssh; exit 1; }
    echo "  SHA-256 sul PC:     $HASH"
    HASH_SRV=$(ssh "${SSHO[@]}" "$REMOTO" "sha256sum /tmp/AO-LRAT.sh 2>/dev/null | cut -d' ' -f1")
    echo "  SHA-256 sul server: ${HASH_SRV:-non calcolabile}"
    if [[ "${HASH_SRV,,}" != "${HASH,,}" ]]; then
        fail "Lo script sul server non coincide con quello del PC: esecuzione annullata."
        ssh "${SSHO[@]}" "$REMOTO" "rm -f /tmp/AO-LRAT.sh"; chiudi_ssh; exit 1
    fi
    ok "Integrita' verificata"
    step "[3/4] Assessment sul server (sudo chiedera' la password dell'utente remoto)"
    # l'hash viene ricontrollato sul server subito prima dell'esecuzione con sudo
    ssh -t "${SSHO[@]}" "$REMOTO" "cd /tmp && echo '$HASH  AO-LRAT.sh' | sha256sum -c --status - && sudo bash /tmp/AO-LRAT.sh $(printf '%q ' "${OPZ[@]}")--output $DEST_SRV"
    DIR_REMOTO=$(ssh "${SSHO[@]}" "$REMOTO" "ls -td $DEST_SRV/AO-LRAT-* 2>/dev/null | head -1")
    step "[4/4] Recupero dei risultati e pulizia del server"
    if [[ -n "$DIR_REMOTO" ]]; then
        mkdir -p "$LOCALE" && chmod 700 "$LOCALE" 2>/dev/null
        scp -rq "${SCPO[@]}" "$REMOTO:$DIR_REMOTO" "$LOCALE/" && ok "Risultati in: $(cd "$LOCALE" && pwd)/$(basename "$DIR_REMOTO")"
    else
        warn "Nessuna cartella di risultati trovata sul server."
    fi
    ssh "${SSHO[@]}" "$REMOTO" "rm -f /tmp/AO-LRAT.sh" && ok "Rimosso /tmp/AO-LRAT.sh dal server"
    chiudi_ssh
    echo
    echo "  Nota di sicurezza: se il server SSH e' stato attivato solo per questo assessment,"
    echo "  sul server va disattivato:  sudo systemctl disable --now ssh   (RHEL/SUSE/Arch: sshd)"
    if [[ -n "$DIR_REMOTO" ]]; then
        H="$LOCALE/$(basename "$DIR_REMOTO")/report.html"
        if [[ -f "$H" ]]; then
            echo -e "\n  Apri il report:  ${G}$H${N}"
            if [[ "$(uname)" == Darwin ]]; then open "$H" 2>/dev/null
            elif command -v xdg-open >/dev/null && [[ -n "${DISPLAY:-}${WAYLAND_DISPLAY:-}" ]]; then xdg-open "$H" >/dev/null 2>&1 &
            fi
        fi
    fi
    exit 0
fi

# =============================================================================
#  MODALITA' LOCALE: privilegi, rilevamento della distribuzione, log
# =============================================================================
if [[ $EUID -ne 0 && -z "${AO_LRAT_TEST_DIR:-}" ]]; then     # AO_LRAT_TEST_*: solo per i test (cartella test/)
    if command -v sudo >/dev/null && [[ $INTERATTIVO -eq 1 ]]; then
        echo "Servono i privilegi di amministratore: rilancio con sudo (verra' chiesta la password)."
        ARGS_SUDO=(); for x in "${ARGS_ORIGINALI[@]}"; do [[ $x == --configura ]] || ARGS_SUDO+=("$x"); done
        [[ $PRELIM_FATTO -eq 1 ]] && ARGS_SUDO+=(--preliminare-fatto)
        exec sudo bash "$SELF" --config "$CONF" --locale "${ARGS_SUDO[@]}"
    fi
    fail "Lancia lo script con sudo:  sudo bash AO-LRAT.sh   (oppure da fuori: bash AO-LRAT.sh --remoto <utente>@<server>)"
    exit 1
fi

OSREL="${AUDIT_TEST_OSREL:-/etc/os-release}"     # AUDIT_TEST_OSREL: solo per i test (cartella test/)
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

AUDIT_DIR="${AO_LRAT_TEST_DIR:-/opt/ao-lrat}"
VARLOG="${AO_LRAT_TEST_VARLOG:-/var/log}"
[[ -z "${AO_LRAT_TEST_DIR:-}" && -d /opt/audit && ! -d "$AUDIT_DIR" ]] && mv /opt/audit "$AUDIT_DIR"   # migrazione dalla 2.0
mkdir -p "$AUDIT_DIR" && chmod 700 "$AUDIT_DIR"
LOG="$VARLOG/ao-lrat.log"
touch "$LOG" && chmod 600 "$LOG"
exec > >(tee -a "$LOG") 2>&1
echo "===== $(date '+%F %T') - AO-LRAT $VERSIONE_SCRIPT su $(hostname) ====="
step "Sistema: ${PRETTY_NAME:-$ID}  |  famiglia: $FAM  |  gestore pacchetti: $PM  |  profilo: $PROFILO"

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
#  CONTROLLO PRELIMINARE: internet, spazio, memoria (spiegato in parole semplici)
# =============================================================================
lynis_cmd() {
    if [[ -x "$AUDIT_DIR/lynis/lynis" ]]; then echo "$AUDIT_DIR/lynis/lynis"
    elif command -v lynis >/dev/null; then command -v lynis; fi
}
MANCANTI=()
[[ -z "$(lynis_cmd)" ]] && MANCANTI+=("lynis")
for t in chkrootkit rkhunter clamscan oscap nmap python3 ss curl; do command -v $t >/dev/null || MANCANTI+=("$t"); done

PROBLEMA=0
misura_risorse
# se il controllo e' gia' stato mostrato nella configurazione guidata si stampano solo i problemi bloccanti
mostra_ok() { [[ $PRELIM_FATTO -eq 1 ]] || ok "$@"; }
mostra_warn() { [[ $PRELIM_FATTO -eq 1 ]] || warn "$@"; }
if [[ $PRELIM_FATTO -eq 1 ]]; then step "Controllo preliminare (gia' mostrato all'inizio: si segnalano solo eventuali blocchi)"
else step "Controllo preliminare"; fi
if [[ $R_INTERNET -eq 1 ]]; then
    mostra_ok "Internet: raggiungibile"; INTERNET=1
else
    INTERNET=0
    if [[ ${#MANCANTI[@]} -gt 0 ]]; then
        fail "Internet non raggiungibile e mancano strumenti (${MANCANTI[*]}): controlla la rete (in VirtualBox: scheda NAT) e riprova."
        PROBLEMA=1
    else
        warn "Internet non raggiungibile: uso firme e definizioni gia' presenti (potrebbero essere vecchie)"
    fi
fi
LIBERO_MB=$R_LIBERO
SERVE_MB=400; [[ $DO_CLAMAV -eq 1 && ! -d /var/lib/clamav ]] && SERVE_MB=1500
if (( LIBERO_MB < SERVE_MB )); then
    fail "Spazio libero insufficiente in /var: ${LIBERO_MB} MB (ne servono circa ${SERVE_MB}). Libera spazio o usa il profilo rapido senza ClamAV."
    PROBLEMA=1
else mostra_ok "Spazio libero: ${LIBERO_MB} MB"; fi
RAM_MB=$R_RAM
if [[ $DO_CLAMAV -eq 1 ]] && (( RAM_MB > 0 && RAM_MB < 1800 )); then
    if [[ $PROFILO == completo ]]; then mostra_warn "Memoria: ${RAM_MB} MB. ClamAV incluso dal profilo completo: la scansione sara' piu' lenta"
    else mostra_warn "Memoria: ${RAM_MB} MB. ClamAV ne usa circa 1 GB e potrebbe rallentare molto: valuta --no-clamav"; fi
else mostra_ok "Memoria: ${RAM_MB} MB"; fi
[[ $PRELIM_FATTO -eq 1 && $PROBLEMA -eq 0 ]] && ok "Nessun problema bloccante"
[[ $PROBLEMA -eq 1 ]] && { fail "Controllo preliminare non superato: assessment non avviato."; exit 1; }


# =============================================================================
#  FASE 1 - INSTALLAZIONE (solo se manca qualcosa)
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

    step "1.5  Baseline di rkhunter"
    if command -v rkhunter >/dev/null; then
        if [[ $FAM == debian && -f /etc/rkhunter.conf ]]; then
            # su Debian/Ubuntu WEB_CMD="/bin/false" impedisce "rkhunter --update"
            [[ -f /etc/rkhunter.conf.orig ]] || cp /etc/rkhunter.conf /etc/rkhunter.conf.orig
            sed -i -E 's|^#?UPDATE_MIRRORS=.*|UPDATE_MIRRORS=1|; s|^#?MIRRORS_MODE=.*|MIRRORS_MODE=0|; s|^WEB_CMD=.*|WEB_CMD=""|' /etc/rkhunter.conf
        fi
        echo "  Calcolo dell'impronta dei file di sistema: puo' richiedere alcuni minuti senza output..."
        rkhunter --propupd --nocolors && ok "Baseline rkhunter creata" || ERR+=("rkhunter baseline")
    fi

    [[ ${#ERR[@]} -eq 0 ]] && ok "Installazione completata" || warn "Installazione con problemi in: ${ERR[*]}"
    return 0
}

# --- dati degli strumenti (firme ClamAV, database rkhunter): scaricati solo se piu' vecchi di un giorno
aggiorna_dati() {
    [[ $INTERNET -eq 1 ]] || { warn "Senza internet: firme e database non aggiornati"; return 0; }
    if command -v rkhunter >/dev/null; then
        if [[ -n $(find "$AUDIT_DIR/.rkhunter-aggiornato" -mmin -1440 2>/dev/null) ]]; then
            ok "Database rkhunter aggiornato da meno di un giorno: salto"
        else
            rkhunter --update --nocolors >/dev/null 2>&1; touch "$AUDIT_DIR/.rkhunter-aggiornato"
            ok "Database rkhunter aggiornato"
        fi
    fi
    if [[ $DO_CLAMAV -eq 1 ]] && command -v freshclam >/dev/null; then
        if [[ -n $(find /var/lib/clamav -maxdepth 1 -name 'daily.c[lv]d' -mmin -1440 2>/dev/null) ]]; then
            ok "Firme ClamAV aggiornate da meno di un giorno: salto il download"
        else
            local attivo="" s
            for s in clamav-freshclam freshclam; do
                systemctl is-active --quiet "$s" 2>/dev/null && attivo=$s && systemctl stop "$s"
            done
            [[ -f /etc/freshclam.conf ]] && sed -i 's/^Example/#Example/' /etc/freshclam.conf
            echo "  Download delle firme ClamAV (prima volta circa 300 MB, poi solo gli aggiornamenti)..."
            freshclam && ok "Firme ClamAV aggiornate" || warn "freshclam non riuscito: si usano le firme presenti"
            [[ -n "$attivo" ]] && systemctl start "$attivo"
        fi
    fi
}

PKG_PRIMA="$AUDIT_DIR/pacchetti-prima.txt"
if [[ $REINST -eq 1 || ${#MANCANTI[@]} -gt 0 ]]; then
    step "Installazione degli strumenti mancanti"
    [[ ${#MANCANTI[@]} -gt 0 ]] && echo "  Mancano: ${MANCANTI[*]}"
    [[ -f "$PKG_PRIMA" ]] || pkg_lista > "$PKG_PRIMA"      # elenco pacchetti PRIMA dello script
    installa || { fail "Installazione interrotta."; exit 1; }
    comm -13 "$PKG_PRIMA" <(pkg_lista) > "$AUDIT_DIR/pacchetti-aggiunti.txt"
else
    ok "Strumenti gia' presenti: installazione non necessaria (--reinstalla per forzarla)"
fi
step "Aggiornamento dei dati degli strumenti"
aggiorna_dati
[[ $SOLO_INST -eq 1 ]] && { echo -e "\n${G}Solo installazione richiesta: fatto.${N}"; exit 0; }


# =============================================================================
#  FASE 2 - RACCOLTA DATI DALLE FONTI (con avanzamento)
# =============================================================================
UTENTE="${SUDO_USER:-$(id -un)}"
HOME_UTENTE=$(getent passwd "$UTENTE" 2>/dev/null | cut -d: -f6); HOME_UTENTE="${HOME_UTENTE:-$HOME}"
HOST=$(hostname); DATA=$(date +%Y-%m-%d_%H%M)
NOME="${ETICHETTA:-$HOST}"; [[ $ANONIMO -eq 1 && -z "$ETICHETTA" ]] && NOME="macchina"
[[ -z "$OUT_BASE" ]] && OUT_BASE="$HOME_UTENTE"
mkdir -p "$OUT_BASE" || { fail "Cartella di output non utilizzabile: $OUT_BASE"; exit 1; }
OUT="${OUT_BASE%/}/AO-LRAT-${NOME}-${DATA}"; RAW="$OUT/output-grezzi"
mkdir -p "$RAW" && chmod 700 "$OUT"          # i risultati descrivono le debolezze: solo il proprietario
declare -A STATO

FASE_N=0; FASE_TOT=8
fase() {   # fase "titolo" "durata tipica"
    FASE_N=$((FASE_N+1))
    local t=$(( $(date +%s) - INIZIO ))
    echo -e "\n${B}[$FASE_N/$FASE_TOT] $1${N}   (trascorsi $((t/60)) min $((t%60)) s; di solito: $2)"
}
if [[ $PROFILO == completo ]]; then
    NMAP_PORTE=(-p-); NMAP_DUR="2-10 min"
    CLAM_DIR=(/home /root /etc /tmp /var/tmp /dev/shm /opt /srv /usr/local); CLAM_DUR="10-30 min"
else
    NMAP_PORTE=(--top-ports 1000); NMAP_DUR="meno di 1 min"
    CLAM_DIR=(/home /root /tmp /var/tmp /dev/shm); CLAM_DUR="1-5 min"
fi

fase "Lynis: configurazione e hardening" "2-6 min"
LYN=$(lynis_cmd)
if [[ -n "$LYN" ]]; then
    ( cd "$(dirname "$LYN")" && "$LYN" audit system --quick --no-colors ) 2>&1 | tee "$RAW/lynis-schermo.txt"
    cp "$VARLOG/lynis.log" "$VARLOG/lynis-report.dat" "$RAW/" 2>/dev/null
    STATO[lynis]="eseguito"
else STATO[lynis]="non disponibile"; warn "Lynis non disponibile"; fi

fase "Vulnerabilita' note: definizioni OVAL della distribuzione" "1-3 min"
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
if [[ -z "$OVAL_URL" ]]; then
    STATO[oval]="non disponibile per ${ID}"
    warn "Nessuna fonte OVAL ufficiale per ${PRETTY_NAME:-$ID}: si usano gli aggiornamenti in sospeso"
elif ! command -v oscap >/dev/null; then
    STATO[oval]="oscap non disponibile"; warn "oscap non disponibile"
else
    mkdir -p "$AUDIT_DIR/oval"
    F="$AUDIT_DIR/oval/$(basename "$OVAL_URL")"; OVAL_XML="${F%.*}"
    if [[ $INTERNET -eq 1 && ( ! -s "$OVAL_XML" || -n $(find "$OVAL_XML" -mmin +1440 2>/dev/null) ) ]]; then
        echo "  Download: $OVAL_URL"
        if curl -fSL --progress-bar "$OVAL_URL" -o "$F"; then
            case "$F" in *.bz2) bunzip2 -f "$F" ;; *.gz) gunzip -f "$F" ;; esac
        elif [[ $ID == debian ]]; then curl -fSL "${OVAL_URL%.bz2}" -o "$OVAL_XML" || rm -f "$OVAL_XML"
        fi
    elif [[ -s "$OVAL_XML" ]]; then ok "Definizioni OVAL scaricate da meno di un giorno: salto il download"; fi
    if [[ -s "$OVAL_XML" ]]; then
        echo "  Valutazione delle definizioni (mostrate solo quelle con esito 'true' = vulnerabile)..."
        oscap oval eval --report "$OUT/oval-report.html" --results "$RAW/oval-results.xml" "$OVAL_XML" \
            2>&1 | tee "$RAW/oval-schermo.txt" | grep -E 'true$' || true
        STATO[oval]="eseguito ($(basename "$OVAL_XML"))"
    else
        STATO[oval]="download non riuscito"; warn "Definizioni OVAL non disponibili"
    fi
fi

fase "Aggiornamenti in sospeso (gestore pacchetti)" "meno di 1 min"
[[ $PM != pacman && $INTERNET -eq 1 ]] && pkg_update >/dev/null 2>&1      # pacman: si usa checkupdates
{
    case $PM in
        apt)
            L=$(apt-get -s -q dist-upgrade 2>/dev/null | grep '^Inst' || true)
            echo "TOTALE=$(grep -c . <<<"$L")"; echo "SICUREZZA=$(grep -ci 'security' <<<"$L")" ;;
        dnf|yum)
            S=$($PM -q updateinfo list --security 2>/dev/null | awk 'NF>=3{print $3}' | sort -u)
            A=$($PM -q check-update 2>/dev/null | awk 'NF==3 && $1 ~ /\./{print $1}' | sort -u)
            echo "TOTALE=$(grep -c . <<<"$A")"; echo "SICUREZZA=$(grep -c . <<<"$S")" ;;
        zypper)
            echo "TOTALE=$(zypper --non-interactive --quiet list-updates 2>/dev/null | grep -c '^v ')"
            echo "SICUREZZA=$(zypper --non-interactive --quiet list-patches --category security 2>/dev/null | grep -c '| security')" ;;
        pacman)
            A=$( (command -v checkupdates >/dev/null && checkupdates) 2>/dev/null || pacman -Qu 2>/dev/null)
            echo "TOTALE=$(grep -c . <<<"$A")"; echo "SICUREZZA=n/d" ;;
        apk)
            echo "TOTALE=$(apk version -l '<' 2>/dev/null | tail -n +2 | grep -c .)"; echo "SICUREZZA=n/d" ;;
    esac
} > "$RAW/aggiornamenti.txt" 2>/dev/null
grep -E '^(TOTALE|SICUREZZA)=' "$RAW/aggiornamenti.txt"
STATO[aggiornamenti]="eseguito ($PM)"

fase "Esposizione di rete: porte in ascolto (ss), servizi (Nmap), firewall, SSH" "$NMAP_DUR"
if command -v ss >/dev/null; then
    ss -tulpn 2>/dev/null | tail -n +2 | tee "$RAW/ss-ascolto.txt"; STATO[ss]="eseguito"
else STATO[ss]="non disponibile"; fi
if command -v nmap >/dev/null; then
    nmap -sV "${NMAP_PORTE[@]}" --open -oN "$RAW/nmap-localhost.txt" localhost 2>&1
    STATO[nmap]="eseguito (${NMAP_PORTE[*]})"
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
# server SSH attivato/installato di recente? (data del collegamento systemd o del pacchetto)
SSH_GIORNI=""
for f in /etc/systemd/system/*.wants/ssh.service /etc/systemd/system/*.wants/sshd.service \
         /etc/systemd/system/*.wants/ssh.socket /var/lib/dpkg/info/openssh-server.list; do
    [[ -e "$f" || -L "$f" ]] || continue
    g=$(( ( $(date +%s) - $(stat -c %Y "$f" 2>/dev/null || echo 0) ) / 86400 ))
    [[ -z "$SSH_GIORNI" || $g -lt $SSH_GIORNI ]] && SSH_GIORNI=$g
done
if command -v rpm >/dev/null && rpm -q openssh-server >/dev/null 2>&1; then
    g=$(( ( $(date +%s) - $(rpm -q --qf '%{INSTALLTIME}' openssh-server 2>/dev/null || echo 0) ) / 86400 ))
    [[ -z "$SSH_GIORNI" || $g -lt $SSH_GIORNI ]] && SSH_GIORNI=$g
fi
SSH_ATTIVO=no
systemctl is-active --quiet ssh 2>/dev/null || systemctl is-active --quiet sshd 2>/dev/null || \
    systemctl is-active --quiet ssh.socket 2>/dev/null && SSH_ATTIVO=si
{ echo "SSH_ATTIVO=$SSH_ATTIVO"; echo "SSH_GIORNI=${SSH_GIORNI:-n/d}"; } > "$RAW/ssh.txt"
cat "$RAW/ssh.txt"

fase "Rootkit: chkrootkit" "1-3 min"
if command -v chkrootkit >/dev/null; then chkrootkit 2>&1 | tee "$RAW/chkrootkit.txt"; STATO[chkrootkit]="eseguito"
else STATO[chkrootkit]="non disponibile"; warn "chkrootkit non disponibile"; fi

fase "Rootkit e integrita' dei file: rkhunter" "1-4 min"
if command -v rkhunter >/dev/null; then
    rkhunter --check --sk --nocolors 2>&1 | tee "$RAW/rkhunter-schermo.txt"
    cp "$VARLOG/rkhunter.log" "$RAW/" 2>/dev/null; STATO[rkhunter]="eseguito"
else STATO[rkhunter]="non disponibile"; warn "rkhunter non disponibile"; fi

fase "Malware: ClamAV (${CLAM_DIR[*]})" "$CLAM_DUR"
if [[ $DO_CLAMAV -eq 1 ]] && command -v clamscan >/dev/null; then
    DIRS=(); for d in "${CLAM_DIR[@]}"; do [[ -d $d ]] && DIRS+=("$d"); done
    clamscan -r --log="$RAW/clamav.txt" "${DIRS[@]}" 2>&1
    STATO[clamav]="eseguito (${DIRS[*]})"
elif [[ $DO_CLAMAV -eq 0 ]]; then STATO[clamav]="saltato (--no-clamav)"
else STATO[clamav]="non disponibile"; warn "ClamAV non disponibile"; fi

# =============================================================================
#  FASE 3 - ANALISI DEL RISCHIO E REPORT
# =============================================================================
fase "Calcolo del rischio (impatto x probabilita') e report" "pochi secondi"
{ for k in "${!STATO[@]}"; do echo "$k=${STATO[$k]}"; done; } > "$RAW/stato-fonti.txt"
case $PM in
    apt) CMD_AGG="sudo apt update && sudo apt full-upgrade" ;;
    dnf|yum) CMD_AGG="sudo $PM upgrade --security" ;;
    zypper) CMD_AGG="sudo zypper patch --category security" ;;
    pacman) CMD_AGG="sudo pacman -Syu" ;;
    apk) CMD_AGG="sudo apk upgrade" ;;
esac
SSH_SERVIZIO=ssh; [[ $FAM != debian ]] && SSH_SERVIZIO=sshd

if ! command -v python3 >/dev/null; then
    warn "python3 non disponibile: niente analisi automatica, restano gli output grezzi in $RAW"
else
if [[ $ANONIMO -eq 1 ]]; then R_IP="(omesso)"; R_UT="(omesso)"
else R_IP="$(hostname -I 2>/dev/null || hostname -i)"; R_UT="$UTENTE"; fi
export A_OUT="$OUT" A_RAW="$RAW" A_HOST="$NOME" A_OS="${PRETTY_NAME:-$ID}" A_KERNEL="$(uname -r)" \
       A_IP="$R_IP" A_DATA="$(date '+%d/%m/%Y %H:%M')" A_UTENTE="$R_UT" A_PROFILO="$PROFILO" \
       A_CMD_AGG="$CMD_AGG" A_PM="$PM" A_VER="$VERSIONE_SCRIPT" A_NOMEFILE="report-${NOME}-${DATA}" \
       A_SSH_SERVIZIO="$SSH_SERVIZIO"
python3 - <<'PY'
# -*- coding: utf-8 -*-
"""Analisi del rischio: legge gli output grezzi, assegna impatto e probabilità
(scale 1-5) a ogni rilevazione, calcola rischio = impatto x probabilità e
genera tabella a schermo, rischi.csv, report.html (semaforo) e report .docx, solo con la libreria standard."""
import os, re, csv, zipfile, datetime, html, json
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

# ---------------------------------------------------------------- SSH attivato di recente
ssh = kv(leggi("ssh.txt"))
g = ssh.get("SSH_GIORNI", "n/d")
if ssh.get("SSH_ATTIVO") == "si" and g.isdigit() and int(g) <= 7:
    aggiungi("Rete", f"Server SSH attivato o installato {'oggi' if g == '0' else g + ' giorni fa'}: se serve solo "
             "per l'assessment aumenta la superficie d'attacco", "Script (systemd / pacchetti)", 3, 2,
             f"Se non serve, a fine lavoro: sudo systemctl disable --now {E['A_SSH_SERVIZIO']}")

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

# ---------------------------------------------------------------- contenuto del report (comune a html e docx)
info = [("Nome host", E["A_HOST"]), ("Sistema operativo", E["A_OS"]), ("Kernel", E["A_KERNEL"]),
        ("Indirizzi IP", E["A_IP"].strip()), ("Data assessment", E["A_DATA"]), ("Eseguito da", E["A_UTENTE"]),
        ("Gestore pacchetti", E["A_PM"]), ("Profilo di scansione", E["A_PROFILO"]), ("Versione AO-LRAT", E["A_VER"])]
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

INT = ["#", "Categoria", "Rilevazione", "Fonti", "I", "P", "R", "Livello", "Contromisura"]
righe_r = [[x["n"], x["categoria"], x["descrizione"], x["fonti"], x["impatto"], x["probabilita"],
            x["rischio"], x["livello"], x["contromisura"]] for x in rischi]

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
          par("Il riepilogo a semaforo con le spiegazioni è in report.html (si apre con il browser). "
              "Gli output originali di ogni strumento sono nella cartella output-grezzi; la tabella dei "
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
# ---------------------------------------------------------------- report.html a semaforo (autonomo, senza librerie)
SPIEGA = {
    "Rete": ("Un servizio di questa macchina è raggiungibile da altri computer della rete.",
             "Ogni servizio esposto è una porta d'ingresso: se ha un difetto o una password debole, un attaccante può entrare da lì."),
    "Vulnerabilità": ("Un programma installato ha un difetto di sicurezza noto e già pubblicato.",
                      "Le vulnerabilità note sono le prime che gli attaccanti provano, spesso in automatico; la correzione esiste già, basta aggiornare."),
    "Manutenzione": ("Ci sono aggiornamenti disponibili che non sono ancora stati installati.",
                     "Un sistema non aggiornato accumula difetti già risolti dai produttori."),
    "Configurazione": ("Un'impostazione del sistema è meno sicura di quanto raccomandato.",
                       "Accessi, permessi o servizi configurati in modo debole rendono un attacco più facile o più dannoso."),
    "Rootkit": ("È stata trovata una traccia compatibile con un rootkit, un programma che nasconde un intruso.",
                "Se confermato, la macchina è compromessa e l'attaccante può averne il controllo completo."),
    "Rootkit/integrità": ("Un controllo di integrità ha dato un avviso su file o configurazioni di sistema.",
                          "Può indicare file di sistema modificati; spesso è un falso allarme, ma va verificato."),
    "Malware": ("Un file corrisponde alla firma di un software dannoso.",
                "Il file può danneggiare il sistema o i dati, oppure diffondersi ad altri computer."),
}
if conteggi["Critico"]:
    sem, sem_t, sem_d = "rosso", "Situazione critica", "Ci sono rischi critici: vanno affrontati subito, a partire da quelli qui sotto."
elif conteggi["Alto"]:
    sem, sem_t, sem_d = "giallo", "Da migliorare", "Nessun rischio critico, ma ci sono rischi alti da correggere."
else:
    sem, sem_t, sem_d = "verde", "Buona", "Nessun rischio critico o alto: restano solo interventi di miglioramento."
h = html.escape
def card(x):
    cosa, perche = SPIEGA.get(x["categoria"], ("", ""))
    return (f'<div class="card l-{x["livello"]}"><div class="top"><span class="badge l-{x["livello"]}">{h(x["livello"])} · '
            f'rischio {x["rischio"]} = {x["impatto"]} × {x["probabilita"]}</span><span class="cat">{h(x["categoria"])}</span></div>'
            f'<h3>{h(CTRL.sub("", x["descrizione"]))}</h3>'
            f'<p><b>Cosa significa:</b> {h(cosa)}</p><p><b>Perché è pericoloso:</b> {h(perche)}</p>'
            f'<p><b>Come risolvere:</b> {h(x["contromisura"])}</p><p class="fonte">Fonte: {h(x["fonti"])}</p></div>')
righe_html = "".join(
    f'<tr data-l="{x["livello"]}"><td>{x["n"]}</td><td><span class="badge l-{x["livello"]}">{x["livello"]}</span></td>'
    f'<td class="num">{x["rischio"]}</td><td class="num">{x["impatto"]}</td><td class="num">{x["probabilita"]}</td>'
    f'<td>{h(x["categoria"])}</td><td>{h(CTRL.sub("", x["descrizione"]))}</td><td>{h(x["fonti"])}</td>'
    f'<td>{h(x["contromisura"])}</td></tr>' for x in rischi)
tab_kv = lambda righe: "".join(f"<tr><th>{h(k)}</th><td>{h(str(v))}</td></tr>" for k, v in righe)
pagina = f"""<!DOCTYPE html><html lang="it"><head><meta charset="utf-8">
<meta name="viewport" content="width=device-width, initial-scale=1"><title>AO-LRAT - {h(E['A_HOST'])}</title>
<style>
:root{{--rosso:#c00000;--alto:#e46c0a;--giallo:#e6b800;--verde:#2e7d32;--blu:#1f3864}}
body{{font-family:system-ui,Segoe UI,Calibri,Arial,sans-serif;margin:0;background:#f4f5f7;color:#1d1d1f}}
header{{background:var(--blu);color:#fff;padding:18px 28px}} header h1{{margin:0;font-size:22px}} header p{{margin:4px 0 0;opacity:.85}}
main{{max-width:1180px;margin:0 auto;padding:20px}}
.box{{background:#fff;border-radius:10px;padding:18px 22px;margin-bottom:18px;box-shadow:0 1px 3px rgba(0,0,0,.08)}}
.sem{{display:flex;align-items:center;gap:22px}} .luci{{background:#222;border-radius:14px;padding:10px;display:flex;flex-direction:column;gap:8px}}
.luce{{width:34px;height:34px;border-radius:50%;background:#444}} .on-rosso .r,.on-giallo .g,.on-verde .v{{box-shadow:0 0 14px currentColor}}
.on-rosso .r{{background:var(--rosso);color:var(--rosso)}} .on-giallo .g{{background:var(--giallo);color:var(--giallo)}} .on-verde .v{{background:var(--verde);color:var(--verde)}}
.sem h2{{margin:0;font-size:26px}} .conti{{display:flex;gap:10px;flex-wrap:wrap;margin-top:10px}}
.conto{{padding:8px 14px;border-radius:8px;color:#fff;font-weight:600}}
.l-Critico{{background:var(--rosso);color:#fff}} .l-Alto{{background:var(--alto);color:#fff}} .l-Medio{{background:var(--giallo);color:#000}} .l-Basso{{background:var(--verde);color:#fff}}
.cards{{display:grid;grid-template-columns:repeat(auto-fill,minmax(340px,1fr));gap:14px}}
.card{{background:#fff;border-radius:10px;padding:14px 16px;border-left:8px solid;box-shadow:0 1px 3px rgba(0,0,0,.08)}}
.card.l-Critico{{border-color:var(--rosso);background:#fff;color:#1d1d1f}} .card.l-Alto{{border-color:var(--alto);background:#fff;color:#1d1d1f}}
.card.l-Medio{{border-color:var(--giallo);background:#fff;color:#1d1d1f}} .card.l-Basso{{border-color:var(--verde);background:#fff;color:#1d1d1f}}
.card h3{{font-size:15px;margin:8px 0}} .card p{{margin:6px 0;font-size:14px}} .fonte{{color:#666;font-size:12px!important}}
.top{{display:flex;justify-content:space-between;align-items:center;gap:8px}} .cat{{color:#555;font-size:13px}}
.badge{{border-radius:6px;padding:2px 8px;font-size:12px;font-weight:600;white-space:nowrap}}
table{{border-collapse:collapse;width:100%;font-size:13px}} th,td{{border-bottom:1px solid #e3e3e3;padding:6px 8px;text-align:left;vertical-align:top}}
thead th{{background:var(--blu);color:#fff;position:sticky;top:0}} td.num{{text-align:center}}
.filtri{{display:flex;gap:8px;flex-wrap:wrap;margin-bottom:10px}} .filtri button{{border:1px solid #bbb;background:#fff;border-radius:6px;padding:6px 12px;cursor:pointer}}
.filtri button.att{{background:var(--blu);color:#fff;border-color:var(--blu)}} .filtri input{{flex:1;min-width:200px;padding:6px 10px;border:1px solid #bbb;border-radius:6px}}
.kv th{{width:260px;background:#f0f2f5}} small{{color:#666}}
</style></head><body>
<header><h1>Risk assessment - {h(E['A_HOST'])}</h1><p>{h(E['A_OS'])} · {h(E['A_DATA'])} · profilo {h(E['A_PROFILO'])} · AO-LRAT {h(E['A_VER'])}</p></header>
<main>
<div class="box sem"><div class="luci on-{sem}"><div class="luce r"></div><div class="luce g"></div><div class="luce v"></div></div>
<div><h2>{sem_t}</h2><div>{h(sem_d)}</div><div class="conti">
<span class="conto l-Critico">Critici: {conteggi['Critico']}</span><span class="conto l-Alto">Alti: {conteggi['Alto']}</span>
<span class="conto l-Medio">Medi: {conteggi['Medio']}</span><span class="conto l-Basso">Bassi: {conteggi['Basso']}</span>
<span class="conto" style="background:var(--blu)">Lynis hardening index: {h(str(hidx))}/100</span></div></div></div>
<div class="box"><h2 style="margin-top:0">I rischi più importanti</h2><div class="cards">{''.join(card(x) for x in rischi[:5]) or '<p>Nessuna rilevazione.</p>'}</div></div>
<div class="box"><h2 style="margin-top:0">Tutti i rischi (rischio = impatto × probabilità)</h2>
<div class="filtri"><button class="att" data-f="">Tutti ({len(rischi)})</button>
<button data-f="Critico">Critici</button><button data-f="Alto">Alti</button><button data-f="Medio">Medi</button><button data-f="Basso">Bassi</button>
<input id="cerca" placeholder="Cerca (es. ssh, firewall, openssl)..."></div>
<div style="max-height:620px;overflow:auto"><table id="t"><thead><tr><th>#</th><th>Livello</th><th>R</th><th>I</th><th>P</th><th>Categoria</th><th>Rilevazione</th><th>Fonti</th><th>Contromisura</th></tr></thead>
<tbody>{righe_html}</tbody></table></div>
<p><small>I = impatto (1-5), P = probabilità (1-5), R = rischio (1-25). Livelli: 1-4 Basso, 5-9 Medio, 10-14 Alto, 15-25 Critico.</small></p></div>
<div class="box"><h2 style="margin-top:0">Dati della macchina e riepilogo</h2><table class="kv">{tab_kv(info)}{tab_kv(riep)}</table></div>
<div class="box"><h2 style="margin-top:0">Fonti utilizzate</h2><table class="kv">{tab_kv(fonti_tab)}</table>
<h3>Metodo</h3><p>{h(metodo)}</p><h3>Limiti</h3><p>{h(limiti)}</p></div>
</main>
<script>
(function(){{var f="",q="",rows=[].slice.call(document.querySelectorAll("#t tbody tr"));
function ap(){{rows.forEach(function(r){{var ok=(!f||r.dataset.l===f)&&(!q||r.textContent.toLowerCase().indexOf(q)>=0);r.style.display=ok?"":"none";}});}}
[].forEach.call(document.querySelectorAll(".filtri button"),function(b){{b.onclick=function(){{
[].forEach.call(document.querySelectorAll(".filtri button"),function(x){{x.classList.remove("att");}});b.classList.add("att");f=b.dataset.f;ap();}};}});
document.getElementById("cerca").oninput=function(e){{q=e.target.value.toLowerCase();ap();}};}})();
</script></body></html>"""
with open(os.path.join(OUT, "report.html"), "w", encoding="utf-8") as f:
    f.write(pagina)
print(f"  Report a semaforo (browser): {os.path.join(OUT, 'report.html')}")

PY
fi

# =============================================================================
#  FASE 4 - PERMESSI, PULIZIA (facoltativa), CONSEGNA DEI RISULTATI
# =============================================================================
chown -R "$UTENTE:$(id -gn "$UTENTE" 2>/dev/null || echo "$UTENTE")" "$OUT" 2>/dev/null
chmod -R go-rwx "$OUT" 2>/dev/null        # i report elencano le debolezze della macchina: solo il proprietario

if [[ $PULISCI -eq 1 ]]; then
    step "Rimozione degli strumenti installati dallo script"
    if [[ -s "$AUDIT_DIR/pacchetti-aggiunti.txt" ]]; then
        echo "  Pacchetti: $(tr '\n' ' ' < "$AUDIT_DIR/pacchetti-aggiunti.txt")"
        # shellcheck disable=SC2046
        pkg_remove $(cat "$AUDIT_DIR/pacchetti-aggiunti.txt") && ok "Pacchetti rimossi" || warn "Rimozione parziale"
    fi
    [[ -f /etc/rkhunter.conf.orig ]] && mv -f /etc/rkhunter.conf.orig /etc/rkhunter.conf 2>/dev/null
    rm -rf "$AUDIT_DIR" && ok "Rimossa $AUDIT_DIR (Lynis, OVAL, elenchi pacchetti)"
fi

IP=$( (hostname -I 2>/dev/null || hostname -i) | tr ' ' '\n' | grep -E '^[0-9]+(\.[0-9]+){3}$' | grep -v '^10\.0\.2\.' | grep -v '^127\.' | head -1)
UT_MSG="$UTENTE"; IP_MSG="${IP:-<server>}"
[[ $ANONIMO -eq 1 ]] && { IP_MSG="<server>"; UT_MSG="<utente>"; }

T_TOT=$(( $(date +%s) - INIZIO ))
echo -e "\n${G}Assessment completato in $((T_TOT/60)) min $((T_TOT%60)) s.${N} Risultati SUL COMPUTER ANALIZZATO in: ${OUT}"
ls -1 "$OUT"
if grep -q '^SSH_ATTIVO=si' "$RAW/ssh.txt" 2>/dev/null && [[ "$SSH_GIORNI" =~ ^[0-9]+$ ]] && (( SSH_GIORNI <= 7 )); then
    echo
    warn "Il server SSH risulta attivato o installato da ${SSH_GIORNI} giorni: se serviva solo per l'assessment,"
    echo "      disattivalo a fine lavoro con:  sudo systemctl disable --now $SSH_SERVIZIO"
fi

# --- download del report dal browser di un altro PC (server web temporaneo, protetto da token)
condividi_report() {
    local ipc="$IP" porta token pid fw="" file_porta
    [[ -z "$ipc" ]] && { warn "Nessun indirizzo di rete utilizzabile per il download"; return 1; }
    token=$(python3 -c 'import secrets; print(secrets.token_urlsafe(9))')
    file_porta=$(mktemp)
    python3 - "$OUT" "$ipc" "$token" "$file_porta" <<'PYSRV' &
import sys, os, io, zipfile, socket, html, threading, http.server
cartella, ip, token, file_porta = sys.argv[1:5]
pref = "/" + token + "/"
class H(http.server.BaseHTTPRequestHandler):
    def log_message(self, *a): pass
    def invia(self, codice, tipo, dati, nome=None):
        self.send_response(codice); self.send_header("Content-Type", tipo)
        self.send_header("Content-Length", str(len(dati))); self.send_header("Cache-Control", "no-store")
        if nome: self.send_header("Content-Disposition", f'attachment; filename="{nome}"')
        self.end_headers(); self.wfile.write(dati)
    def do_GET(self):
        if not self.path.startswith(pref):
            return self.invia(404, "text/plain", b"Non trovato")
        rich = self.path[len(pref):]
        if rich in ("", "index.html"):
            voci = sorted(f for f in os.listdir(cartella) if os.path.isfile(os.path.join(cartella, f)))
            righe = "".join(f'<li><a href="{html.escape(f)}">{html.escape(f)}</a></li>' for f in voci)
            pag = (f"<!DOCTYPE html><meta charset=utf-8><title>AO-LRAT</title><body style='font-family:sans-serif;max-width:700px;margin:30px auto'>"
                   f"<h2>AO-LRAT - risultati dell'assessment</h2><p><a href='tutto.zip'><b>Scarica tutto (ZIP)</b></a></p>"
                   f"<p>Oppure i singoli file:</p><ul>{righe}</ul><p style='color:#666'>Il report a semaforo e' report.html, "
                   f"il report Word e' il file .docx.</p></body>")
            return self.invia(200, "text/html; charset=utf-8", pag.encode())
        if rich == "tutto.zip":
            buf = io.BytesIO()
            with zipfile.ZipFile(buf, "w", zipfile.ZIP_DEFLATED) as z:
                for rad, _, files in os.walk(cartella):
                    for f in files:
                        p = os.path.join(rad, f); z.write(p, os.path.relpath(p, os.path.dirname(cartella)))
            print(f"  Scaricato: tutto.zip ({self.client_address[0]})", flush=True)
            return self.invia(200, "application/zip", buf.getvalue(), os.path.basename(cartella) + ".zip")
        nome = os.path.basename(rich)
        p = os.path.join(cartella, nome)
        if nome != rich or not os.path.isfile(p):
            return self.invia(404, "text/plain", b"Non trovato")
        tipo = {"html": "text/html; charset=utf-8", "csv": "text/csv; charset=utf-8"}.get(nome.rsplit(".", 1)[-1], "application/octet-stream")
        print(f"  Scaricato: {nome} ({self.client_address[0]})", flush=True)
        with open(p, "rb") as fh:
            return self.invia(200, tipo, fh.read(), None if tipo.startswith("text/html") else nome)
for porta in range(8000, 8100):
    try:
        srv = http.server.ThreadingHTTPServer((ip, porta), H); break
    except OSError:
        continue
else:
    sys.exit(1)
open(file_porta, "w").write(str(porta))
threading.Timer(900, srv.shutdown).start()        # si spegne comunque dopo 15 minuti
srv.serve_forever()
PYSRV
    pid=$!
    for _ in 1 2 3 4 5 6 7 8 9 10; do [[ -s "$file_porta" ]] && break; sleep 0.3; done
    porta=$(cat "$file_porta" 2>/dev/null); rm -f "$file_porta"
    [[ -n "$porta" ]] || { warn "Impossibile avviare il server web temporaneo"; kill "$pid" 2>/dev/null; return 1; }
    # apre la porta nel firewall solo per il tempo del download
    if command -v ufw >/dev/null && grep -q 'Status: active' <<<"$(ufw status 2>/dev/null)"; then
        ufw allow "$porta/tcp" >/dev/null && fw=ufw
    elif systemctl is-active --quiet firewalld 2>/dev/null; then
        firewall-cmd --add-port="$porta/tcp" >/dev/null && fw=firewalld
    fi
    chiudi_condivisione() {
        kill "$pid" 2>/dev/null; wait "$pid" 2>/dev/null
        [[ $fw == ufw ]] && ufw delete allow "$porta/tcp" >/dev/null
        [[ $fw == firewalld ]] && firewall-cmd --remove-port="$porta/tcp" >/dev/null
        ok "Server web temporaneo spento${fw:+ e porta $porta richiusa nel firewall}"
    }
    trap 'chiudi_condivisione; exit 130' INT TERM
    echo
    echo -e "  Apri questo indirizzo nel browser del tuo PC (es. Windows) e scarica i file:"
    echo -e "      ${G}http://${ipc}:${porta}/${token}/${N}"
    echo    "  Il link funziona solo con il codice finale, solo per questa cartella e si spegne entro 15 minuti."
    read -r -t 900 -p "  Premi Invio qui quando hai finito di scaricare... " _ </dev/tty
    echo
    chiudi_condivisione
    trap - INT TERM
}
CONDIVISO=0
if [[ $INTERATTIVO -eq 1 && "$CONDIVIDI" != no ]] && command -v python3 >/dev/null; then
    r=si
    if [[ "$CONDIVIDI" != si ]]; then
        echo
        chiedi_sn r "Vuoi scaricare il report sul tuo PC dal browser (link temporaneo)?" si
    fi
    [[ $r == si ]] && condividi_report && CONDIVISO=1
fi
if [[ $CONDIVISO -eq 0 ]]; then
    echo
    echo "Per avere i risultati sul tuo PC (Linux/macOS/Windows), dal PC e non da qui:"
    echo "  scp -r ${UT_MSG}@${IP_MSG}:${OUT} ."
    echo "Oppure la prossima volta lancia l'assessment dal PC:  bash AO-LRAT.sh --remoto ${UT_MSG}@${IP_MSG}"
fi
