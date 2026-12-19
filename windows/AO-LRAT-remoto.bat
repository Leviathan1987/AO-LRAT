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

REM --- lettura di ao-lrat.conf (righe CHIAVE=valore, # = commento) -----
for %%K in (MODALITA SERVER_UTENTE SERVER_INDIRIZZO SERVER_PORTA CARTELLA_OUTPUT_SERVER CARTELLA_RISULTATI_PC ETICHETTA ANONIMO NO_CLAMAV PULISCI PROFILO CONDIVIDI) do set "CFG_%%K="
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

REM --- server: argomento, altrimenti ao-lrat.conf ------------------------
if not defined DEST if defined CFG_SERVER_UTENTE if defined CFG_SERVER_INDIRIZZO set "DEST=!CFG_SERVER_UTENTE!@!CFG_SERVER_INDIRIZZO!"
if not defined DEST ( echo [ERRORE] Nessun server indicato. & goto errore )
echo !DEST! | find "@" >nul || ( echo [ERRORE] Formato non valido: usa utente@indirizzo & goto errore )
if not defined PORTA set "PORTA=!CFG_SERVER_PORTA!"
if not defined PORTA set "PORTA=22"

REM --- opzioni da trasmettere al server ------------------------------
set "PROF=!A_PROF!"
if not defined PROF set "PROF=!CFG_PROFILO!"
if /i not "!PROF!"=="completo" set "PROF=rapido"
set "OPZ= --non-interattivo --locale --!PROF!"
call :si "!CFG_NO_CLAMAV!" && set "A_CLAM=1"
call :si "!CFG_ANONIMO!"   && set "A_ANON=1"
call :si "!CFG_PULISCI!"   && set "A_PUL=1"
if defined A_CLAM set "OPZ=!OPZ! --no-clamav"
if defined A_ANON set "OPZ=!OPZ! --anonimo"
if defined A_PUL  set "OPZ=!OPZ! --pulisci"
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
scp -P !PORTA! "%SCRIPT%" "!DEST!:/tmp/AO-LRAT.sh" || ( echo [ERRORE] Copia non riuscita. & goto errore )

echo.
echo === 2/3  Verifica di integrita' e assessment sul server (sudo chiedera' la password) ===
ssh -t -p !PORTA! !DEST! "cd /tmp && if echo '!HASH!  AO-LRAT.sh' | sha256sum -c --status -; then echo '  [OK] Integrita verificata (SHA-256)'; sudo bash /tmp/AO-LRAT.sh!OPZ! --output !DSRV!; else echo '  [ERRORE] Lo script sul server non coincide con quello del PC: esecuzione annullata'; fi; rm -f /tmp/AO-LRAT.sh; d=$(ls -td !DSRV!/AO-LRAT-* 2>/dev/null | head -1); rm -rf $HOME/AO-LRAT-ultimo; [ -d ${d:-/inesistente} ] && cp -r $d $HOME/AO-LRAT-ultimo && chmod -R go-rwx $HOME/AO-LRAT-ultimo"

echo.
echo === 3/3  Recupero dei risultati e pulizia del server ===
for /f "delims=" %%T in ('powershell -NoProfile -Command "Get-Date -Format yyyy-MM-dd_HHmm"') do set "TS=%%T"
set "LOCALE=!BASE_PC!\AO-LRAT-!ETIC!-!TS!"
if not exist "!BASE_PC!" mkdir "!BASE_PC!"
scp -r -P !PORTA! "!DEST!:AO-LRAT-ultimo" "!LOCALE!" || ( echo [ERRORE] Recupero non riuscito. & goto errore )
ssh -p !PORTA! !DEST! "rm -rf $HOME/AO-LRAT-ultimo /tmp/AO-LRAT.sh" && echo   [OK] Server ripulito: rimossi /tmp/AO-LRAT.sh e ~/AO-LRAT-ultimo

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
echo   AO-LRAT - configurazione guidata, si fa una volta sola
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
echo   Impostazioni consigliate: profilo rapido, ClamAV sulle cartelle a rischio,
echo   report con il nome della macchina, strumenti mantenuti sul server.
set "R=" & set /p "R=  Usare le impostazioni consigliate? [S/n]: "
if /i not "!R!"=="n" goto guidata_consigliate
set "R=" & set /p "R=  Profilo: 1 = rapido, 2 = completo [1]: "
if "!R!"=="2" ( set "CFG_PROFILO=completo" ) else ( set "CFG_PROFILO=rapido" )
if not defined CFG_CARTELLA_RISULTATI_PC set "CFG_CARTELLA_RISULTATI_PC=%CARTELLA%risultati"
set /p "CFG_CARTELLA_RISULTATI_PC=  Cartella su questo PC per i risultati [!CFG_CARTELLA_RISULTATI_PC!]: "
set /p "CFG_ETICHETTA=  Nome della macchina nel report, Invio = nome host [!CFG_ETICHETTA!]: "
set "R=" & set /p "R=  Report anonimo, senza nome host, IP e utente? [s/N]: "
call :si "!R!" && set "CFG_ANONIMO=si" || set "CFG_ANONIMO=no"
set "R=" & set /p "R=  Saltare del tutto ClamAV? [s/N]: "
call :si "!R!" && set "CFG_NO_CLAMAV=si" || set "CFG_NO_CLAMAV=no"
set "R=" & set /p "R=  Rimuovere gli strumenti installati a fine assessment? [s/N]: "
call :si "!R!" && set "CFG_PULISCI=si" || set "CFG_PULISCI=no"
goto guidata_salva
:guidata_consigliate
if not defined CFG_PROFILO set "CFG_PROFILO=rapido"
if not defined CFG_ANONIMO set "CFG_ANONIMO=no"
if not defined CFG_NO_CLAMAV set "CFG_NO_CLAMAV=no"
if not defined CFG_PULISCI set "CFG_PULISCI=no"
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
) || ( echo [ERRORE] Impossibile scrivere !CONF_NUOVO! & exit /b 1 )
set "CONF=!CONF_NUOVO!"
echo.
echo   Configurazione salvata. Le prossime volte basta lanciare AO-LRAT-remoto.bat
exit /b 0

:si
for %%V in (si s 1 yes y true) do if /i "%~1"=="%%V" exit /b 0
exit /b 1

:errore
echo.
pause
exit /b 1
