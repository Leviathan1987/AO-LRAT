@echo off
setlocal EnableExtensions EnableDelayedExpansion
REM ===================================================================
REM  AO-LRAT-remoto.bat  -  assessment di un server Linux da un PC Windows
REM
REM  Copia AO-LRAT.sh (quello del repository) sul server via SSH, ne verifica
REM  l'integrita' (SHA-256), lo esegue con sudo, riporta i risultati sul PC,
REM  pulisce il server e apre il report a semaforo nel browser.
REM
REM  Alla prima esecuzione chiede i dati principali e li salva in ao-lrat.conf
REM  nella cartella principale del repository; poi parte senza domande.
REM
REM  Uso:
REM    AO-LRAT-remoto.bat                         usa ao-lrat.conf (prima volta: domande)
REM    AO-LRAT-remoto.bat --configura             rifa' la configurazione guidata
REM    AO-LRAT-remoto.bat <utente>@<server>       ignora server/utente del file
REM    AO-LRAT-remoto.bat <utente>@<server> -p 2222 --completo --no-clamav --anonimo --pulisci
REM
REM  Requisiti: client OpenSSH di Windows (ssh, scp), certutil (incluso).
REM ===================================================================

set "CARTELLA=%~dp0"
set "SCRIPT="
if exist "%CARTELLA%AO-LRAT.sh"    set "SCRIPT=%CARTELLA%AO-LRAT.sh"
if exist "%CARTELLA%..\AO-LRAT.sh" set "SCRIPT=%CARTELLA%..\AO-LRAT.sh"
set "CONF="
if exist "%CARTELLA%ao-lrat.conf"    set "CONF=%CARTELLA%ao-lrat.conf"
if exist "%CARTELLA%..\ao-lrat.conf" set "CONF=%CARTELLA%..\ao-lrat.conf"
set "CONF_NUOVO=%CARTELLA%ao-lrat.conf"
if exist "%CARTELLA%..\AO-LRAT.sh" set "CONF_NUOVO=%CARTELLA%..\ao-lrat.conf"
for %%I in ("!CONF_NUOVO!") do set "CONF_NUOVO=%%~fI"
if defined CONF for %%I in ("!CONF!") do set "CONF=%%~fI"
if defined SCRIPT for %%I in ("!SCRIPT!") do set "SCRIPT=%%~fI"
REM chiave SSH dedicata ad AO-LRAT (facoltativa): evita di reinserire la password SSH
set "KEY=%USERPROFILE%\.ssh\ao-lrat_ed25519"
set "SSHK=-o ConnectTimeout=10"

REM --- lettura di ao-lrat.conf (righe CHIAVE=valore, # = commento) -----
for %%K in (MODALITA SERVER_UTENTE SERVER_INDIRIZZO SERVER_PORTA CARTELLA_OUTPUT_SERVER CARTELLA_RISULTATI_PC ETICHETTA ANONIMO NO_CLAMAV PULISCI PROFILO CONDIVIDI CHIEDI_SEMPRE CHIAVE_SSH) do set "CFG_%%K="
if defined CONF (
    for /f "usebackq eol=# tokens=1,* delims==" %%A in ("%CONF%") do (
        set "K=%%A" & set "K=!K: =!"
        set "V=%%B"
        if defined V set "V=!V:"=!"
        set "CFG_!K!=!V!"
    )
)

REM --- argomenti (prevalgono sul file) -------------------------------
set "DEST=" & set "PORTA=" & set "A_CLAM=" & set "A_ANON=" & set "A_PUL=" & set "A_CONF=" & set "A_PROF="
:leggi_arg
if "%~1"=="" goto fine_arg
if /i "%~1"=="-p"          ( set "PORTA=%~2" & shift & goto prossimo )
if /i "%~1"=="--no-clamav" ( set "A_CLAM=1" & goto prossimo )
if /i "%~1"=="--anonimo"   ( set "A_ANON=1" & goto prossimo )
if /i "%~1"=="--pulisci"   ( set "A_PUL=1"  & goto prossimo )
if /i "%~1"=="--completo"  ( set "A_PROF=completo" & goto prossimo )
if /i "%~1"=="--rapido"    ( set "A_PROF=rapido" & goto prossimo )
if /i "%~1"=="--configura" ( set "A_CONF=1" & goto prossimo )
set "DEST=%~1"
:prossimo
shift
goto leggi_arg
:fine_arg

if not defined SCRIPT ( echo [ERRORE] AO-LRAT.sh non trovato vicino a questo file. & goto errore )
where ssh >nul 2>&1 || ( echo [ERRORE] Client OpenSSH non installato: Impostazioni ^> App ^> Funzionalita' facoltative ^> Client OpenSSH & goto errore )

REM --- configurazione guidata: prima esecuzione o --configura ----------
set "SERVER_OK="
if defined CFG_SERVER_UTENTE if defined CFG_SERVER_INDIRIZZO set "SERVER_OK=1"
if defined A_CONF call :guidata || goto errore
if not defined A_CONF if not defined DEST if not defined SERVER_OK call :guidata || goto errore
if not defined A_CONF if not defined DEST if defined SERVER_OK if /i "!CFG_CHIEDI_SEMPRE!"=="si" call :guidata || goto errore

REM --- server: argomento, altrimenti ao-lrat.conf ------------------------
if not defined DEST if defined CFG_SERVER_UTENTE if defined CFG_SERVER_INDIRIZZO set "DEST=!CFG_SERVER_UTENTE!@!CFG_SERVER_INDIRIZZO!"
if not defined DEST ( echo [ERRORE] Nessun server indicato. & goto errore )
echo !DEST! | find "@" >nul || ( echo [ERRORE] Formato non valido: usa utente@indirizzo & goto errore )
if not defined PORTA set "PORTA=!CFG_SERVER_PORTA!"
if not defined PORTA set "PORTA=22"
if /i "!CFG_CHIAVE_SSH!"=="si" if exist "!KEY!" set "SSHK=-o ConnectTimeout=10 -i "!KEY!""

REM --- opzioni da trasmettere al server ------------------------------
set "PROF=!A_PROF!"
if not defined PROF set "PROF=!CFG_PROFILO!"
if /i not "!PROF!"=="completo" set "PROF=rapido"
set "OPZ= --non-interattivo --locale --!PROF!"
if /i not "!PROF!"=="completo" call :si "!CFG_NO_CLAMAV!" && set "A_CLAM=1"
call :si "!CFG_ANONIMO!"   && set "A_ANON=1"
call :si "!CFG_PULISCI!"   && set "A_PUL=1"
if defined A_CLAM set "OPZ=!OPZ! --no-clamav"
if defined A_ANON set "OPZ=!OPZ! --anonimo"
if defined A_PUL  set "OPZ=!OPZ! --pulisci"
if defined PRE_FATTO set "OPZ=!OPZ! --preliminare-fatto"
set "ETIC=!CFG_ETICHETTA!"
if defined ETIC set "OPZ=!OPZ! --etichetta '!ETIC!'"
if not defined ETIC set "ETIC=server"
if defined CFG_CARTELLA_OUTPUT_SERVER ( set "DSRV='!CFG_CARTELLA_OUTPUT_SERVER!'" ) else ( set "DSRV=$HOME/AO-LRAT-risultati" )
set "BASE_PC=!CFG_CARTELLA_RISULTATI_PC!"
if not defined BASE_PC set "BASE_PC=%CARTELLA%risultati"

REM --- impronta SHA-256 dello script del repository -----------------
set "HASH="
for /f "skip=1 delims=" %%H in ('certutil -hashfile "%SCRIPT%" SHA256') do if not defined HASH set "HASH=%%H"
set "HASH=!HASH: =!"
if not defined HASH ( echo [ERRORE] Impossibile calcolare l'impronta SHA-256 dello script. & goto errore )

echo.
echo AO-LRAT: assessment remoto, profilo !PROF!
echo   Porta SSH: !PORTA!   opzioni:!OPZ!
if defined CONF ( echo   Configurazione: !CONF! ) else ( echo   Configurazione: !CONF_NUOVO! )
echo   SHA-256 dello script: !HASH!
echo.
echo === 1/3  Copia di AO-LRAT.sh sul server ===
scp !SSHK! -P !PORTA! "%SCRIPT%" "!DEST!:/tmp/AO-LRAT.sh" || ( call :errore_connessione !DEST! & goto errore )

echo.
echo === 2/3  Verifica di integrita' e assessment sul server (sudo chiedera' la password) ===
ssh -t !SSHK! -p !PORTA! !DEST! "cd /tmp && if echo '!HASH!  AO-LRAT.sh' | sha256sum -c --status -; then echo '  [OK] Integrita verificata (SHA-256)'; sudo bash /tmp/AO-LRAT.sh!OPZ! --output !DSRV!; else echo '  [ERRORE] Lo script sul server non coincide con quello del PC: esecuzione annullata'; fi; rm -f /tmp/AO-LRAT.sh; d=$(ls -td !DSRV!/AO-LRAT-* 2>/dev/null | head -1); rm -rf $HOME/AO-LRAT-ultimo; [ -d ${d:-/inesistente} ] && cp -r $d $HOME/AO-LRAT-ultimo && chmod -R go-rwx $HOME/AO-LRAT-ultimo"

echo.
echo === 3/3  Recupero dei risultati e pulizia del server ===
for /f "delims=" %%T in ('powershell -NoProfile -Command "Get-Date -Format yyyy-MM-dd_HHmm"') do set "TS=%%T"
set "LOCALE=!BASE_PC!\AO-LRAT-!ETIC!-!TS!"
if not exist "!BASE_PC!" mkdir "!BASE_PC!"
echo   L'assessment e' finito: ora serve ancora la password SSH per scaricare i risultati.
echo   Il server chiude la connessione se la password non arriva entro circa 2 minuti.
pause
set "TENT=0"
:recupero
set /a TENT+=1
scp -r !SSHK! -P !PORTA! "!DEST!:AO-LRAT-ultimo" "!LOCALE!" && goto recupero_ok
if !TENT! GEQ 3 goto recupero_fallito
echo.
echo   [AVVISO] Recupero non riuscito, tentativo !TENT! di 3: i risultati sono ancora sul server.
echo   Premere un tasto per riprovare, poi inserire subito la password.
pause
goto recupero
:recupero_fallito
echo.
echo [ERRORE] Recupero non riuscito dopo 3 tentativi. I risultati sono ancora sul server, in ~/AO-LRAT-ultimo.
echo   Per scaricarli a mano:   scp -r -P !PORTA! !DEST!:AO-LRAT-ultimo "!LOCALE!"
echo   Poi per pulire il server: ssh -p !PORTA! !DEST! "rm -rf ~/AO-LRAT-ultimo /tmp/AO-LRAT.sh"
goto errore
:recupero_ok
ssh !SSHK! -p !PORTA! !DEST! "rm -rf $HOME/AO-LRAT-ultimo /tmp/AO-LRAT.sh" && echo   [OK] Server ripulito: rimossi /tmp/AO-LRAT.sh e ~/AO-LRAT-ultimo

if exist "!LOCALE!\report.html" ( start "" "!LOCALE!\report.html" ) else ( for %%F in ("!LOCALE!\*.docx") do start "" "%%F" )
start "" "!LOCALE!"
echo.
echo Risultati in: !LOCALE!
echo.
echo Nota di sicurezza: se il server SSH e' stato attivato solo per questo assessment,
echo sul server va disattivato con:  sudo systemctl disable --now ssh   [RHEL/SUSE/Arch: sshd]
pause
exit /b 0

:guidata
echo.
echo ==================================================================
echo   AO-LRAT - configurazione guidata
echo   Le risposte vengono salvate in: !CONF_NUOVO!
echo   Invio = valore tra parentesi quadre. Per rifarla: --configura
echo ==================================================================
set /p "CFG_SERVER_UTENTE=  Utente SSH sul server, con sudo [!CFG_SERVER_UTENTE!]: "
set /p "CFG_SERVER_INDIRIZZO=  Indirizzo IP o nome del server [!CFG_SERVER_INDIRIZZO!]: "
if not defined CFG_SERVER_PORTA set "CFG_SERVER_PORTA=22"
set /p "CFG_SERVER_PORTA=  Porta SSH [!CFG_SERVER_PORTA!]: "
if not defined CFG_SERVER_UTENTE ( echo [ERRORE] Utente obbligatorio: configurazione non salvata. & exit /b 1 )
if not defined CFG_SERVER_INDIRIZZO ( echo [ERRORE] Indirizzo obbligatorio: configurazione non salvata. & exit /b 1 )
echo.
echo   Chiave SSH: con una chiave dedicata la password SSH si inserisce una volta sola, ora,
echo   e non viene piu' chiesta; resta solo quella di sudo. Si puo' rimuovere in ogni momento.
if not defined CFG_CHIAVE_SSH set "CFG_CHIAVE_SSH=si"
call :chiedi_sn CFG_CHIAVE_SSH "Usare una chiave SSH per non reinserire la password?"
if /i "!CFG_CHIAVE_SSH!"=="si" call :prepara_chiave !CFG_SERVER_UTENTE!@!CFG_SERVER_INDIRIZZO! !CFG_SERVER_PORTA!
echo.
echo   Controllo preliminare del server !CFG_SERVER_INDIRIZZO!: serve a scegliere profilo e ClamAV.
if /i not "!CFG_CHIAVE_SSH!"=="si" echo   Connessione via SSH: viene chiesta la password di !CFG_SERVER_UTENTE!.
set "PRE_FILE=%TEMP%\ao-lrat-preliminare.txt"
if exist "!PRE_FILE!" del "!PRE_FILE!"
ssh !SSHK! -p !CFG_SERVER_PORTA! !CFG_SERVER_UTENTE!@!CFG_SERVER_INDIRIZZO! "i=0; (curl -fsI --max-time 10 https://github.com >/dev/null 2>&1 || wget -q --spider --timeout=10 https://github.com >/dev/null 2>&1) && i=1; l=$(df -Pm /var 2>/dev/null | awk 'NR==2{print $4}'); r=$(awk '/^MemTotal:/{print int($2/1024)}' /proc/meminfo 2>/dev/null); c=0; [ -d /var/lib/clamav ] && c=1; echo AOLRAT $i ${l:-0} ${r:-0} $c" > "!PRE_FILE!"
set "R_INT=" & set "R_LIB=" & set "R_RAM=" & set "R_CDB="
if exist "!PRE_FILE!" for /f "usebackq tokens=1-5" %%a in ("!PRE_FILE!") do if "%%a"=="AOLRAT" ( set "R_INT=%%b" & set "R_LIB=%%c" & set "R_RAM=%%d" & set "R_CDB=%%e" )
if exist "!PRE_FILE!" del "!PRE_FILE!"
if not defined R_RAM ( call :errore_connessione !CFG_SERVER_UTENTE!@!CFG_SERVER_INDIRIZZO! & exit /b 1 )
set "PRE_FATTO=1"
set "NCD=no" & set "SERVE=400"
if "!R_CDB!"=="0" set "SERVE=1500"
if "!R_INT!"=="1" ( echo   [OK] Internet: raggiungibile ) else ( echo   [AVVISO] Internet non raggiungibile: senza rete non si possono installare gli strumenti mancanti, VirtualBox: scheda NAT )
if !R_LIB! LSS 400 (
    echo   [AVVISO] Spazio libero in /var: !R_LIB! MB, insufficiente anche senza ClamAV: liberare spazio prima di avviare
) else if !R_LIB! LSS !SERVE! (
    echo   [AVVISO] Spazio libero in /var: !R_LIB! MB: non basta per le firme ClamAV, circa 1500 MB: profilo rapido senza ClamAV
    set "NCD=si"
) else ( echo   [OK] Spazio libero in /var: !R_LIB! MB )
if !R_RAM! GTR 0 if !R_RAM! LSS 1800 (
    echo   [AVVISO] Memoria: !R_RAM! MB: ClamAV ne usa circa 1 GB e sara' lento: con il profilo rapido e' consigliato saltarlo
    set "NCD=si"
)
if !R_RAM! GEQ 1800 echo   [OK] Memoria: !R_RAM! MB
if "!NCD!"=="si" ( echo   -^> Con il profilo completo ClamAV viene usato comunque; con il rapido la domanda propone di saltarlo. ) else ( echo   -^> Risorse sufficienti per entrambi i profili. )
set "CFG_NO_CLAMAV=!NCD!"
echo.
echo   Altre impostazioni, Invio = valore tra parentesi quadre:
set "PD=1" & if /i "!CFG_PROFILO!"=="completo" set "PD=2"
echo   Profilo di scansione:
echo     1 rapido   5-15 min: Nmap sulle 1000 porte piu' usate, ClamAV solo sulle cartelle
echo                dove di solito finisce il malware: /home /root /tmp /var/tmp /dev/shm.
echo                Adatto per una prima valutazione o per ripetere l'assessment spesso.
echo     2 completo 20-45 min: Nmap su tutte le 65535 porte, ClamAV anche su /etc /opt /srv
echo                /usr/local. Adatto per la valutazione finale o un server in produzione.
set "R=" & set /p "R=  Profilo: 1 rapido, 2 completo [!PD!]: "
if not defined R set "R=!PD!"
if "!R!"=="2" ( set "CFG_PROFILO=completo" ) else ( set "CFG_PROFILO=rapido" )
if not defined CFG_CARTELLA_RISULTATI_PC set "CFG_CARTELLA_RISULTATI_PC=%CARTELLA%risultati"
set /p "CFG_CARTELLA_RISULTATI_PC=  Cartella su questo PC per i risultati [!CFG_CARTELLA_RISULTATI_PC!]: "
set "ED=!CFG_ETICHETTA!" & if not defined ED set "ED=nome host"
set /p "CFG_ETICHETTA=  Nome della macchina nel report [!ED!]: "
call :chiedi_sn CFG_ANONIMO "Report anonimo, senza nome host, IP e utente?"
if /i "!CFG_PROFILO!"=="completo" ( set "CFG_NO_CLAMAV=no" & echo   [OK] Profilo completo: ClamAV incluso, firme complete e scansione estesa ) else ( call :chiedi_sn CFG_NO_CLAMAV "Saltare del tutto ClamAV?" )
call :chiedi_sn CFG_PULISCI "Rimuovere gli strumenti installati a fine assessment?"
if not defined CFG_CHIEDI_SEMPRE set "CFG_CHIEDI_SEMPRE=si"
call :chiedi_sn CFG_CHIEDI_SEMPRE "Fare queste domande a ogni avvio? n = le prossime volte parte subito"
:guidata_salva
> "!CONF_NUOVO!" (
    echo # ao-lrat.conf - creato dalla configurazione guidata di AO-LRAT-remoto.bat
    echo # Modificabile con il Blocco note; escluso da git.
    echo MODALITA=remoto
    echo SERVER_UTENTE=!CFG_SERVER_UTENTE!
    echo SERVER_INDIRIZZO=!CFG_SERVER_INDIRIZZO!
    echo SERVER_PORTA=!CFG_SERVER_PORTA!
    echo PROFILO=!CFG_PROFILO!
    echo CARTELLA_OUTPUT_SERVER=!CFG_CARTELLA_OUTPUT_SERVER!
    echo CARTELLA_RISULTATI_PC=!CFG_CARTELLA_RISULTATI_PC!
    echo ETICHETTA=!CFG_ETICHETTA!
    echo ANONIMO=!CFG_ANONIMO!
    echo NO_CLAMAV=!CFG_NO_CLAMAV!
    echo PULISCI=!CFG_PULISCI!
    echo CHIEDI_SEMPRE=!CFG_CHIEDI_SEMPRE!
    echo CHIAVE_SSH=!CFG_CHIAVE_SSH!
) || ( echo [ERRORE] Impossibile scrivere !CONF_NUOVO! & exit /b 1 )
set "CONF=!CONF_NUOVO!"
echo.
if /i "!CFG_CHIEDI_SEMPRE!"=="si" ( echo   Configurazione salvata. A ogni avvio le domande ripartiranno con queste risposte. ) else ( echo   Configurazione salvata. Le prossime volte basta lanciare AO-LRAT-remoto.bat )
exit /b 0




:prepara_chiave
REM %1 = utente@server, %2 = porta
if not exist "%USERPROFILE%\.ssh" mkdir "%USERPROFILE%\.ssh"
if exist "!KEY!" goto chiave_presente
echo   Creazione della chiave SSH di AO-LRAT: !KEY!
ssh-keygen -q -t ed25519 -N "" -C ao-lrat -f "!KEY!"
if not exist "!KEY!.pub" goto chiave_errore
:chiave_presente
set "SSHK=-o ConnectTimeout=10 -i "!KEY!""
ssh -o BatchMode=yes -o ConnectTimeout=10 -i "!KEY!" -p %2 %1 true >nul 2>&1
if not errorlevel 1 (
    echo   [OK] Accesso con chiave SSH gia' attivo: la password SSH non serve
    exit /b 0
)
echo   Installazione della chiave sul server: viene chiesta la password di %1, per l'ultima volta.
type "!KEY!.pub" | ssh -o ConnectTimeout=10 -p %2 %1 "umask 077; mkdir -p ~/.ssh; cat >> ~/.ssh/authorized_keys"
ssh -o BatchMode=yes -o ConnectTimeout=10 -i "!KEY!" -p %2 %1 true >nul 2>&1
if errorlevel 1 goto chiave_errore
echo   [OK] Chiave installata: dalle prossime connessioni la password SSH non serve piu'
exit /b 0
:chiave_errore
echo   [AVVISO] Chiave SSH non attivata: si continua con la password.
set "SSHK=-o ConnectTimeout=10"
exit /b 0
:errore_connessione
echo.
echo [ERRORE] Connessione SSH a %~1 non riuscita. Controlla, nell'ordine:
echo     1. la macchina e' accesa e ha finito l'avvio
echo     2. l'indirizzo e' giusto: sulla macchina "ip -br a"; VirtualBox: scheda solo host, rete 192.168.56.x
echo     3. il server SSH e' attivo: sulla macchina "systemctl is-active ssh"; altrimenti "sudo systemctl enable --now ssh"
echo     4. il firewall lascia passare SSH: "sudo ufw allow OpenSSH"
echo     5. utente e password sono giusti: utente = nome di login sulla macchina, non l'indirizzo IP
echo   Da Windows si puo' provare con:  ping %~1
exit /b 0
:chiedi_sn
set "D=!%~1!" & if /i not "!D!"=="si" set "D=no"
if "!D!"=="si" ( set "SG=S/n" ) else ( set "SG=s/N" )
set "R=" & set /p "R=  %~2 [!SG!]: "
if not defined R set "R=!D!"
call :si "!R!" && set "%~1=si" || set "%~1=no"
exit /b 0
:si
for %%V in (si s 1 yes y true) do if /i "%~1"=="%%V" exit /b 0
exit /b 1

:errore
echo.
pause
exit /b 1
