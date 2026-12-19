@echo off
setlocal EnableExtensions EnableDelayedExpansion
REM ===================================================================
REM  AO-LRAT-remoto.bat  -  assessment di un server Linux da un PC Windows
REM
REM  Copia AO-LRAT.sh sul server via SSH, lo esegue con sudo e riporta i
REM  risultati sul PC, aprendo il report Word.
REM
REM  Alla prima esecuzione chiede i dati principali (server, porta, opzioni)
REM  e li salva in ao-lrat.conf nella cartella principale del repository;
REM  dalle volte successive parte in automatico senza domande.
REM
REM  Uso:
REM    AO-LRAT-remoto.bat                         usa ao-lrat.conf (prima volta: domande)
REM    AO-LRAT-remoto.bat --configura             rifa' la configurazione guidata
REM    AO-LRAT-remoto.bat <utente>@<server>       ignora server/utente del file
REM    AO-LRAT-remoto.bat <utente>@<server> -p 2222 --no-clamav --anonimo --pulisci
REM
REM  Requisiti: client OpenSSH di Windows (ssh, scp).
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
for %%K in (MODALITA SERVER_UTENTE SERVER_INDIRIZZO SERVER_PORTA CARTELLA_OUTPUT_SERVER CARTELLA_RISULTATI_PC ETICHETTA ANONIMO NO_CLAMAV PULISCI) do set "CFG_%%K="
if defined CONF (
    for /f "usebackq eol=# tokens=1,* delims==" %%A in ("%CONF%") do (
        set "K=%%A" & set "K=!K: =!"
        set "V=%%B"
        if defined V set "V=!V:"=!"
        set "CFG_!K!=!V!"
    )
)

REM --- argomenti (prevalgono sul file) -------------------------------
set "DEST=" & set "PORTA=" & set "A_CLAM=" & set "A_ANON=" & set "A_PUL=" & set "A_CONF="
:leggi_arg
if "%~1"=="" goto fine_arg
if /i "%~1"=="-p"          ( set "PORTA=%~2" & shift & goto prossimo )
if /i "%~1"=="--no-clamav" ( set "A_CLAM=1" & goto prossimo )
if /i "%~1"=="--anonimo"   ( set "A_ANON=1" & goto prossimo )
if /i "%~1"=="--pulisci"   ( set "A_PUL=1"  & goto prossimo )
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
set "OPZ="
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

echo.
echo AO-LRAT: assessment remoto
echo   Porta SSH: !PORTA!   opzioni:!OPZ!
if defined CONF ( echo   Configurazione: !CONF! ) else ( echo   Configurazione: nessun ao-lrat.conf )
echo.
echo === 1/3  Copia di AO-LRAT.sh sul server ===
scp -P !PORTA! "%SCRIPT%" "!DEST!:/tmp/AO-LRAT.sh" || ( echo [ERRORE] Copia non riuscita. & goto errore )

echo.
echo === 2/3  Assessment sul server (sudo chiedera' la password) ===
ssh -t -p !PORTA! !DEST! "sudo bash /tmp/AO-LRAT.sh --non-interattivo --locale!OPZ! --output !DSRV!; d=$(ls -td !DSRV!/AO-LRAT-* 2>/dev/null | head -1); rm -rf $HOME/AO-LRAT-ultimo; [ -d ${d:-/inesistente} ] && cp -r $d $HOME/AO-LRAT-ultimo"

echo.
echo === 3/3  Recupero dei risultati ===
for /f "delims=" %%T in ('powershell -NoProfile -Command "Get-Date -Format yyyy-MM-dd_HHmm"') do set "TS=%%T"
set "LOCALE=!BASE_PC!\AO-LRAT-!ETIC!-!TS!"
if not exist "!BASE_PC!" mkdir "!BASE_PC!"
scp -r -P !PORTA! "!DEST!:AO-LRAT-ultimo" "!LOCALE!" || ( echo [ERRORE] Recupero non riuscito. & goto errore )

for %%F in ("!LOCALE!\*.docx") do start "" "%%F"
start "" "!LOCALE!"
echo.
echo Risultati in: !LOCALE!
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
if not defined CFG_CARTELLA_RISULTATI_PC set "CFG_CARTELLA_RISULTATI_PC=%CARTELLA%risultati"
set /p "CFG_CARTELLA_RISULTATI_PC=  Cartella su questo PC per i risultati [!CFG_CARTELLA_RISULTATI_PC!]: "
set /p "CFG_ETICHETTA=  Nome della macchina nel report, Invio = nome host [!CFG_ETICHETTA!]: "
set "R=" & set /p "R=  Report anonimo, senza nome host, IP e utente? [s/N]: "
call :si "!R!" && set "CFG_ANONIMO=si" || set "CFG_ANONIMO=no"
set "R=" & set /p "R=  Saltare ClamAV, la scansione piu' lenta? [s/N]: "
call :si "!R!" && set "CFG_NO_CLAMAV=si" || set "CFG_NO_CLAMAV=no"
set "R=" & set /p "R=  Rimuovere gli strumenti installati a fine assessment? [s/N]: "
call :si "!R!" && set "CFG_PULISCI=si" || set "CFG_PULISCI=no"
if not defined CFG_SERVER_UTENTE ( echo [ERRORE] Utente obbligatorio: configurazione non salvata. & exit /b 1 )
if not defined CFG_SERVER_INDIRIZZO ( echo [ERRORE] Indirizzo obbligatorio: configurazione non salvata. & exit /b 1 )
> "!CONF_NUOVO!" (
    echo # ao-lrat.conf - creato dalla configurazione guidata di AO-LRAT-remoto.bat
    echo # Modificabile con il Blocco note; escluso da git.
    echo MODALITA=remoto
    echo SERVER_UTENTE=!CFG_SERVER_UTENTE!
    echo SERVER_INDIRIZZO=!CFG_SERVER_INDIRIZZO!
    echo SERVER_PORTA=!CFG_SERVER_PORTA!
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
