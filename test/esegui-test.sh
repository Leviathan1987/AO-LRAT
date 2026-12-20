#!/usr/bin/env bash
# =============================================================================
#  test/esegui-test.sh  -  test automatici di AO-LRAT (senza VM e senza root)
#
#  Simula le distribuzioni (file os-release finti), i gestori pacchetti, gli
#  strumenti di sicurezza e SSH con piccoli programmi di prova ("stub") che
#  restituiscono output realistici. Tutto avviene in una cartella temporanea:
#  il sistema reale non viene modificato e nessun pacchetto viene installato.
#
#  Uso:   bash test/esegui-test.sh            (dalla cartella del repository)
#         bash test/esegui-test.sh --esempio esempi   rigenera il report di esempio (dati simulati)
#  Esito: elenco delle prove con OK / ERRORE e codice di uscita 0 se tutto ok.
#  Nota:  verifica la logica dello script, non sostituisce la prova su una VM reale.
# =============================================================================
set -uo pipefail
REPO="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
T="$(mktemp -d /tmp/ao-lrat-test.XXXXXX)"
trap 'rm -rf "$T" /tmp/AO-LRAT.sh' EXIT
mkdir -p "$T"/{bin,rbin,osrel,lynisrc/lynis-3.1.7,log,dati,home,remhome}
export AO_LRAT_TEST_DIR="$T/dati" AO_LRAT_TEST_VARLOG="$T/log"
PASS=0; FAIL=0
esito() { if [[ $2 -eq 0 ]]; then echo "  OK      $1"; PASS=$((PASS+1)); else echo "  ERRORE  $1"; FAIL=$((FAIL+1)); fi; }
pulito() { sed 's/\x1b\[[0-9;]*m//g; s/\r//g' "$1"; }

# ----------------------------------------------------------------- os-release finti
mk_os() { printf '%s\n' "${@:2}" > "$T/osrel/$1"; }
mk_os ubuntu 'PRETTY_NAME="Ubuntu 26.04.1 LTS"' ID=ubuntu ID_LIKE=debian 'VERSION_ID="26.04"' VERSION_CODENAME=resolute
mk_os debian 'PRETTY_NAME="Debian GNU/Linux 13 (trixie)"' ID=debian 'VERSION_ID="13"' VERSION_CODENAME=trixie
mk_os rocky  'PRETTY_NAME="Rocky Linux 9.6"' 'ID="rocky"' 'ID_LIKE="rhel centos fedora"' 'VERSION_ID="9.6"'
mk_os alma   'PRETTY_NAME="AlmaLinux 9.6"' 'ID="almalinux"' 'ID_LIKE="rhel centos fedora"' 'VERSION_ID="9.6"'
mk_os fedora 'PRETTY_NAME="Fedora Linux 45"' ID=fedora VERSION_ID=45
mk_os leap   'PRETTY_NAME="openSUSE Leap 15.6"' 'ID="opensuse-leap"' 'ID_LIKE="suse opensuse"' 'VERSION_ID="15.6"'
mk_os arch   'PRETTY_NAME="Arch Linux"' ID=arch
mk_os mint   'PRETTY_NAME="Linux Mint 22"' ID=linuxmint 'ID_LIKE="ubuntu debian"' 'VERSION_ID="22"' VERSION_CODENAME=wilma
mk_os gentoo 'PRETTY_NAME="Gentoo Linux"' ID=gentoo

# ----------------------------------------------------------------- stub degli strumenti
cat > "$T/lynisrc/lynis-3.1.7/lynis" <<'E'
#!/bin/bash
echo "[ Lynis 3.1.7 ]"; echo "[+] SSH Support ... [ DONE ]"
cat > "$AO_LRAT_TEST_VARLOG/lynis-report.dat" <<'R'
hardening_index=61
warning[]=SSH-7408|PermitRootLogin is set to yes|-|Set PermitRootLogin to no|
warning[]=FIRE-4512|iptables module(s) loaded, but no rules active|-|-|
suggestion[]=AUTH-9230|Configure password hashing rounds in /etc/login.defs|-|-|
suggestion[]=BANN-7126|Add a legal banner to /etc/issue|-|-|
R
echo log > "$AO_LRAT_TEST_VARLOG/lynis.log"
E
chmod +x "$T/lynisrc/lynis-3.1.7/lynis"; tar czf "$T/lynis.tgz" -C "$T/lynisrc" lynis-3.1.7
mk() { printf '#!/bin/bash\n%s\n' "$2" > "$T/bin/$1"; chmod +x "$T/bin/$1"; }
mk apt-get 'if [[ "$*" == *"-s"*dist-upgrade* ]]; then echo "Inst openssl [3.0.13-1] (3.0.13-2 Ubuntu:26.04/resolute-security [amd64])"; echo "Inst vim [9.1-1] (9.1-2 Ubuntu:26.04/resolute-updates [amd64])"; fi; exit 0'
mk dpkg-query 'printf "bash\ncoreutils\n"'
mk rpm 'if [[ "$1" == "-q" ]]; then exit 1; fi; printf "bash\ncoreutils\n"'
for p in dnf zypper pacman apk; do mk $p 'if [[ "$*" == *updateinfo*security* ]]; then echo "RLSA-2026:1 Important/Sec. openssl-3.0.7-28.el9.x86_64"; fi; if [[ "$*" == *check-update* ]]; then echo "openssl.x86_64 1:3.0.7-28.el9 baseos"; fi; exit 0'; done
mk curl 'out=""; prev=""; for a in "$@"; do [[ $prev == -o ]] && out=$a; prev=$a; done
case "$*" in *api.github.com*) echo "  \"tag_name\": \"3.1.7\","; exit 0;; *archive/refs/tags*) cp "'"$T"'/lynis.tgz" "$out"; exit 0;;
*oval*|*security-data*) echo "<oval_definitions/>" > /tmp/ao-ov.xml; case "$out" in *.bz2) bzip2 -c /tmp/ao-ov.xml > "$out";; *.gz) gzip -c /tmp/ao-ov.xml > "$out";; *) cp /tmp/ao-ov.xml "$out";; esac; rm -f /tmp/ao-ov.xml; exit 0;; esac; exit 0'
mk oscap 'while [ $# -gt 0 ]; do case $1 in --report) r=$2; shift;; --results) x=$2; shift;; esac; shift; done; echo "<html/>" > "$r"
cat > "$x" <<X
<oval_results xmlns="http://oval.mitre.org/XMLSchema/oval-results-5"><oval_definitions xmlns="http://oval.mitre.org/XMLSchema/oval-definitions-5"><definitions>
<definition id="oval:a:1" class="patch"><metadata><title>USN-7001-1 -- OpenSSH vulnerabilities</title><advisory><severity>High</severity></advisory></metadata></definition>
<definition id="oval:a:2" class="patch"><metadata><title>USN-7002-1 -- libxml2 vulnerability</title><advisory><severity>Medium</severity></advisory></metadata></definition>
</definitions></oval_definitions><results><system><definitions><definition definition_id="oval:a:1" result="true"/><definition definition_id="oval:a:2" result="true"/></definitions></system></results></oval_results>
X
echo "Definition oval:a:1: true"'
mk ss 'echo "Netid State Recv-Q Send-Q Local Address:Port Peer Address:Port Process"
echo "tcp LISTEN 0 4096 0.0.0.0:22 0.0.0.0:* users:((\"sshd\",pid=812,fd=3))"
echo "tcp LISTEN 0 80 127.0.0.1:3306 0.0.0.0:* users:((\"mysqld\",pid=900,fd=20))"
echo "tcp LISTEN 0 32 0.0.0.0:21 0.0.0.0:* users:((\"vsftpd\",pid=950,fd=3))"'
mk nmap 'while [ $# -gt 0 ]; do case $1 in -oN) f=$2; shift;; esac; shift; done; printf "21/tcp open  ftp     vsftpd 3.0.5\n22/tcp open  ssh     OpenSSH 9.9p1\n" > "$f"; cat "$f"'
mk chkrootkit 'echo "Checking ls... not infected"; echo "Checking bindshell... INFECTED (PORTS:  465)"'
mk rkhunter 'echo "Checking system commands... [ OK ]"; printf "[10:00:01] Warning: SSH root access allowed\n" > "$AO_LRAT_TEST_VARLOG/rkhunter.log"'
mk clamscan 'for a; do case $a in --log=*) f=${a#--log=};; esac; done; printf "/tmp/eicar.com: Eicar-Test-Signature FOUND\n\n----------- SCAN SUMMARY -----------\nInfected files: 1\n" > "$f"; cat "$f"'
mk freshclam 'echo "daily.cvd updated"'
mk systemctl 'exit 1'
mk ufw 'echo "Status: inactive"'
mk chown 'exit 0'
# ssh/scp finti: eseguono "sul server" in locale (HOME separata, nessuna rete)
cat > "$T/rbin/ssh" <<E
#!/bin/bash
args=(); while [[ \$# -gt 0 ]]; do case \$1 in -p|-o) shift 2;; -t) shift;; -O) exit 0;; *) args+=("\$1"); shift;; esac; done
cmd="\${args[*]:1}"; [[ -z "\$cmd" ]] && exit 0
HOME="$T/remhome" PATH="$T/bin:\$PATH" AUDIT_TEST_OSREL="$T/osrel/ubuntu" bash -c "\${cmd/sudo /SUDO_USER=\$(id -un) }"
E
cat > "$T/rbin/scp" <<E
#!/bin/bash
args=(); while [[ \$# -gt 0 ]]; do case \$1 in -P|-o) shift 2;; -q|-r|-rq) shift;; *) args+=("\$1"); shift;; esac; done
src="\${args[0]#*:}"; dst="\${args[1]#*:}"; src="\${src//\\\$HOME/$T/remhome}"; cp -r "\$src" "\$dst"
[[ -n "\${ALTERA:-}" && "\$dst" == /tmp/AO-LRAT.sh ]] && echo "# alterato" >> /tmp/AO-LRAT.sh; exit 0
E
chmod +x "$T/rbin/"*

esegui() {   # esegui <distro> <log> <opzioni...>
    local d=$1 l=$2; shift 2
    rm -rf "$AO_LRAT_TEST_DIR"; HOME="$T/home" PATH="$T/bin:$PATH" AUDIT_TEST_OSREL="$T/osrel/$d" \
        bash "$REPO/AO-LRAT.sh" "$@" > "$l" 2>&1
}
if [[ "${1:-}" == --esempio ]]; then
    DEST="${2:-esempi}"; mkdir -p "$DEST"
    esegui ubuntu "$T/es.txt" --non-interattivo --locale --etichetta esempio-server --anonimo --output "$T/es"
    D=$(ls -d "$T"/es/*/)
    cp "$D/report.html" "$DEST/esempio-report.html"; cp "$D"/*.docx "$DEST/esempio-report.docx"; cp "$D/rischi.csv" "$DEST/esempio-rischi.csv"
    pulito "$T/es.txt" | sed -n '/Riepilogo:/,/Report a semaforo/p' | sed -E "s|$T/es|/home/<utente>|g" > "$DEST/esempio-terminale.txt"
    echo "Esempio generato in $DEST (dati simulati dei test)"; exit 0
fi
echo "AO-LRAT - test automatici (cartella temporanea: $T)"

echo "-- sintassi"
bash -n "$REPO/AO-LRAT.sh"; esito "AO-LRAT.sh: sintassi bash" $?
sed -n '/^python3 - <<.PY.$/,/^PY$/p' "$REPO/AO-LRAT.sh" | sed '1d;$d' > "$T/a.py"; python3 -m py_compile "$T/a.py"; esito "analisi Python: sintassi" $?

echo "-- distribuzioni (installazione simulata + assessment)"
for d in ubuntu debian rocky alma fedora leap arch mint; do
    esegui $d "$T/$d.txt" --non-interattivo --locale --reinstalla --output "$T/out-$d"
    r=$?; [[ $r -eq 0 ]] && ls "$T/out-$d"/*/report.html >/dev/null 2>&1; esito "$d: assessment e report" $?
done
grep -q "EPEL" "$T/rocky.txt"; esito "rocky: attivazione EPEL" $?
grep -q "Nessuna fonte OVAL ufficiale" "$T/arch.txt"; esito "arch: OVAL saltato con avviso" $?
esegui gentoo "$T/gentoo.txt" --non-interattivo --locale; [[ $? -ne 0 ]] && grep -q "non supportata" "$T/gentoo.txt"; esito "gentoo: rifiutata con messaggio chiaro" $?

echo "-- report e modello di rischio"
D=$(ls -d "$T"/out-ubuntu/*/);
python3 -c "import zipfile,sys; z=zipfile.ZipFile(sys.argv[1]); assert 'word/document.xml' in z.namelist()" "$D"/*.docx; esito "report Word valido" $?
grep -q "Situazione critica" "$D/report.html"; esito "report HTML: semaforo rosso con rischi critici" $?
head -1 "$D/rischi.csv" | grep -q "Impatto;Probabilità;Rischio;Livello"; esito "rischi.csv: intestazione" $?
awk -F';' 'NR>1 && $7 != $5*$6 {e=1} END{exit e}' "$D/rischi.csv"; esito "rischio = impatto x probabilità su ogni riga" $?
grep -q "Porta 21/tcp.*FTP" "$D/rischi.csv" && grep -q "Critico" "$D/rischi.csv"; esito "FTP esposto classificato come critico" $?
grep -q "OpenSSH vulnerabilities.*servizio esposto" "$D/rischi.csv"; esito "OVAL + ss: vulnerabilità di servizio esposto (probabilità alzata)" $?
[[ ! -e "$D/report.md" ]]; esito "niente report.md (snellito)" $?
[[ "$(stat -c %a "$D")" == 700 ]]; esito "cartella risultati con permessi 700" $?

echo "-- profili e opzioni"
esegui ubuntu "$T/p1.txt" --non-interattivo --locale --rapido --output "$T/o1"; grep -q -- "--top-ports 1000" "$T/o1"/*/output-grezzi/stato-fonti.txt; esito "profilo rapido: Nmap porte principali" $?
esegui ubuntu "$T/p2.txt" --non-interattivo --locale --completo --output "$T/o2"; grep -q -- "-p-" "$T/o2"/*/output-grezzi/stato-fonti.txt; esito "profilo completo: Nmap tutte le porte" $?
esegui ubuntu "$T/p3.txt" --non-interattivo --locale --anonimo --output "$T/o3"; ! grep -q "$(hostname)" "$T/o3"/*/report.html; esito "report anonimo senza nome host" $?
grep -q "saltato" <(esegui ubuntu "$T/p4.txt" --non-interattivo --locale --no-clamav --output "$T/o4"; cat "$T/o4"/*/output-grezzi/stato-fonti.txt); esito "--no-clamav" $?
grep -q "Controllo preliminare" "$T/p1.txt"; esito "controllo preliminare eseguito" $?
grep -q "\[8/8\]" "$T/p1.txt"; esito "avanzamento a fasi [n/8]" $?

echo "-- configurazione guidata"
if command -v script >/dev/null; then
    W="$T/wiz"; mkdir -p "$W"; cp "$REPO/AO-LRAT.sh" "$W/"
    # risposte: computer=Invio, profilo=2 (ClamAV non chiesto), cartella/nome=Invio, anonimo=s, pulisci/download=Invio, ogni-avvio=n, poi "n" al download
    printf '\n2\n\n\ns\n\n\nn\nn\n' | HOME="$T/home" PATH="$T/bin:$PATH" AUDIT_TEST_OSREL="$T/osrel/ubuntu" script -qec "bash $W/AO-LRAT.sh" /dev/null > "$T/w1.txt" 2>&1
    grep -q '^MODALITA=locale' "$W/ao-lrat.conf" 2>/dev/null; esito "prima esecuzione: configurazione salvata" $?
    [[ $(grep -oE 'Profilo: 1 rapido|Cartella per i risultati|Nome della macchina|Report anonimo|Saltare del tutto ClamAV|Rimuovere gli strumenti|download del report dal browser\?|a ogni avvio\?' "$T/w1.txt" | wc -l) -ge 7 ]] && grep -q 'Nmap su tutte le 65535' "$T/w1.txt"; esito "domande e spiegazione dei profili mostrate" $?
    grep -q 'Profilo completo: ClamAV incluso' "$T/w1.txt" && ! grep -q 'Saltare del tutto ClamAV' "$T/w1.txt" && grep -q '^NO_CLAMAV=no' "$W/ao-lrat.conf"; esito "profilo completo: ClamAV incluso senza chiedere" $?
    [[ $(grep -c '^ *\[OK\] Memoria\|^ *\[!\] *Memoria' "$T/w1.txt") -le 1 ]] && grep -q 'Nessun problema bloccante' "$T/w1.txt"; esito "controllo preliminare mostrato una volta sola" $?
    grep -q '^PROFILO=completo' "$W/ao-lrat.conf" && grep -q '^ANONIMO=si' "$W/ao-lrat.conf" && grep -q '^CONDIVIDI=chiedi' "$W/ao-lrat.conf"; esito "risposte e default salvati (completo, anonimo, download)" $?
    [[ "$(stat -c %a "$W/ao-lrat.conf" 2>/dev/null)" == 600 ]]; esito "ao-lrat.conf con permessi 600" $?
    HOME="$T/home" PATH="$T/bin:$PATH" AUDIT_TEST_OSREL="$T/osrel/ubuntu" script -qec "bash $W/AO-LRAT.sh --no-condividi" /dev/null < /dev/null > "$T/w2.txt" 2>&1
    ! grep -q "configurazione guidata" "$T/w2.txt" && grep -q "Report Word" "$T/w2.txt"; esito "seconda esecuzione: nessuna domanda" $?
    sed -i 's/^CHIEDI_SEMPRE=.*/CHIEDI_SEMPRE=si/' "$W/ao-lrat.conf"
    printf '\n\n\n\n\n\n\n\nn\n' | HOME="$T/home" PATH="$T/bin:$PATH" AUDIT_TEST_OSREL="$T/osrel/ubuntu" script -qec "bash $W/AO-LRAT.sh" /dev/null > "$T/w3.txt" 2>&1
    grep -q "domande di avvio" "$T/w3.txt" && grep -q "Report Word" "$T/w3.txt" && grep -q '^PROFILO=completo' "$W/ao-lrat.conf" && grep -q '^CHIEDI_SEMPRE=si' "$W/ao-lrat.conf"
    esito "CHIEDI_SEMPRE=si: domande a ogni avvio, risposte precedenti come default" $?
    awk '/Controllo preliminare di questo computer/{c=NR} /Profilo di scansione/{p=NR} END{exit !(c && p && c<p)}' "$T/w1.txt"
    esito "controllo preliminare mostrato prima della scelta del profilo" $?
    W4="$T/wiz4"; mkdir -p "$W4"; cp "$REPO/AO-LRAT.sh" "$W4/"
    printf '\n\n\n\n\n\n\n\n\nn\n' | AO_LRAT_TEST_RAM=1024 HOME="$T/home" PATH="$T/bin:$PATH" AUDIT_TEST_OSREL="$T/osrel/ubuntu" script -qec "bash $W4/AO-LRAT.sh" /dev/null > "$T/w4.txt" 2>&1
    grep -q "consigliato saltarlo" "$T/w4.txt" && grep -q '^NO_CLAMAV=si' "$W4/ao-lrat.conf"
    esito "poca memoria, profilo rapido: proposto di saltare ClamAV" $?
    grep -q '^CHIEDI_SEMPRE=si' "$W4/ao-lrat.conf"; esito "domande a ogni avvio: predefinito si" $?
else
    echo "  (saltati: comando 'script' non disponibile)"
fi

echo "-- configurazione guidata remota (SSH simulato)"
if command -v script >/dev/null; then
    W5="$T/wizrem"; mkdir -p "$W5"; cp "$REPO/AO-LRAT.sh" "$W5/"; rm -rf "$AO_LRAT_TEST_DIR"
    # risposte: 2 (altro computer), utente, indirizzo, porta=Invio, poi Invio a tutto tranne ogni-avvio=n
    printf '2\nutente\n192.0.2.10\n\n\n\n\n\n\n\nn\n' | HOME="$T/home" PATH="$T/rbin:$T/bin:$PATH" script -qec "bash $W5/AO-LRAT.sh" /dev/null > "$T/w5.txt" 2>&1
    awk '/Controllo preliminare del server/{c=NR} /Profilo di scansione/{p=NR} END{exit !(c && p && c<p)}' "$T/w5.txt" && grep -q "Spazio libero in /var" "$T/w5.txt"
    esito "remoto: controllo preliminare del server prima della scelta del profilo" $?
    grep -q "gia' mostrato all'inizio" "$T/w5.txt" && grep -q "Report Word" "$T/w5.txt"
    esito "remoto: sul server il controllo non viene ripetuto per intero" $?
    PATH="$T/bin:$PATH" bash -c "$(sed -n '/^MISURA_REMOTA=/p' "$REPO/AO-LRAT.sh"); bash -c \"\$MISURA_REMOTA\"" | grep -qE '^AOLRAT [01] [0-9]+ [0-9]+ [01]$'
    esito "remoto: comando di misura delle risorse" $?
fi
echo "-- modalita' remota (SSH simulato)"
W="$T/rem"; mkdir -p "$W"; cp "$REPO/AO-LRAT.sh" "$W/"
printf 'MODALITA=remoto\nSERVER_UTENTE=utente\nSERVER_INDIRIZZO=192.0.2.10\nSERVER_PORTA=2222\nETICHETTA=lab\n' > "$W/ao-lrat.conf"
rm -rf "$AO_LRAT_TEST_DIR"; HOME="$T/home" PATH="$T/rbin:$T/bin:$PATH" bash "$W/AO-LRAT.sh" > "$T/r1.txt" 2>&1
grep -q "Integrita' verificata" "$T/r1.txt"; esito "verifica SHA-256 superata" $?
ls "$T/home/AO-LRAT-risultati"/AO-LRAT-lab-*/report.html >/dev/null 2>&1; esito "risultati riportati sul PC (~/AO-LRAT-risultati)" $?
[[ ! -e /tmp/AO-LRAT.sh ]]; esito "/tmp/AO-LRAT.sh rimosso dal server" $?
rm -rf "$AO_LRAT_TEST_DIR"; ALTERA=1 HOME="$T/home" PATH="$T/rbin:$T/bin:$PATH" bash "$W/AO-LRAT.sh" > "$T/r2.txt" 2>&1
[[ $? -ne 0 ]] && grep -q "non coincide" "$T/r2.txt" && [[ ! -e /tmp/AO-LRAT.sh ]]; esito "script alterato: esecuzione bloccata e file rimosso" $?

echo "-- download dal browser"
if command -v script >/dev/null && command -v curl >/dev/null; then
    ( (sleep 8; printf '\n') | HOME="$T/home" PATH="$T/bin:$PATH" AUDIT_TEST_OSREL="$T/osrel/ubuntu" \
        script -qec "bash $REPO/AO-LRAT.sh --locale --condividi --no-clamav --output $T/o5" /dev/null > "$T/b.txt" 2>&1 ) &
    URL=""; for _ in $(seq 1 30); do URL=$(pulito "$T/b.txt" 2>/dev/null | grep -oE 'http://[0-9.]+:[0-9]+/[A-Za-z0-9_-]+/' | head -1); [[ -n $URL ]] && break; sleep 0.3; done
    BASEU="${URL%/*/}"
    [[ -n "$URL" ]] && curl -s "$URL" | grep -q "Scarica tutto"; esito "pagina di download raggiungibile con il codice" $?
    [[ "$(/usr/bin/curl -s -o /dev/null -w '%{http_code}' "$BASEU/")" == 404 ]]; esito "senza codice: accesso negato (404)" $?
    [[ "$(/usr/bin/curl -s -o /dev/null -w '%{http_code}' --path-as-is "${URL}../../etc/passwd")" == 404 ]]; esito "tentativo di uscire dalla cartella: negato (404)" $?
    wait; grep -q "spento" "$T/b.txt"; esito "server web spento a fine download" $?
else
    echo "  (saltati: servono 'script' e 'curl')"
fi

echo
echo "Risultato: $PASS OK, $FAIL ERRORI"
[[ $FAIL -eq 0 ]]
