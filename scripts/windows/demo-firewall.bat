@echo off
title [TERMINAL 2]  FIREWALL SDN  --  Ryu REST API  (OpenFlow 1.3)
color 0B
set "FW=docker exec ryu-controller python /tools/fwctl.py"

:MENU
cls
echo.
echo  =====================================================
echo    TERMINAL 2 : PARE-FEU SDN DYNAMIQUE
echo    Controleur Ryu  --  API REST ofctl_rest
echo  =====================================================
echo.
echo    [1]  BLOQUER   le ping (ICMP)
echo    [2]  DEBLOQUER le ping (ICMP)
echo    [3]  BLOQUER   un port TCP/UDP (ex : tcp 22)
echo    [4]  Isoler completement les noeuds (tout IPv4)
echo    [5]  Voir les regles du firewall (+ compteurs)
echo    [6]  Voir toute la table OpenFlow
echo    [7]  Supprimer toutes les regles
echo    [Q]  Quitter
echo.
set "CHOIX="
set /p CHOIX="  Votre choix : "

if /i "%CHOIX%"=="1" goto BLOCK
if /i "%CHOIX%"=="2" goto UNBLOCK
if /i "%CHOIX%"=="3" goto PORT
if /i "%CHOIX%"=="4" goto ISOLATE
if /i "%CHOIX%"=="5" goto RULES
if /i "%CHOIX%"=="6" goto FLOWS
if /i "%CHOIX%"=="7" goto FLUSH
if /i "%CHOIX%"=="Q" goto END
goto MENU

:BLOCK
echo.
%FW% block icmp
echo   --^> Observez Terminal 1 : le ping s'arrete
goto PAUSE

:UNBLOCK
echo.
%FW% unblock icmp
echo   --^> Observez Terminal 1 : le ping reprend
goto PAUSE

:PORT
echo.
set "PROTO=tcp"
set /p PROTO="  Protocole (tcp/udp) [tcp] : "
set "PORT="
set /p PORT="  Port de destination (ex : 22) : "
if "%PORT%"=="" goto MENU
%FW% block %PROTO% --port %PORT%
echo   (pour le retirer : option 7, ou  sdn unblock %PROTO% --port %PORT%)
goto PAUSE

:ISOLATE
echo.
%FW% block ip
echo   --^> Plus aucun trafic IPv4 entre les noeuds (option 7 pour retablir)
goto PAUSE

:RULES
echo.
%FW% rules
goto PAUSE

:FLOWS
echo.
%FW% flows
goto PAUSE

:FLUSH
echo.
%FW% flush
goto PAUSE

:PAUSE
echo.
pause
goto MENU

:END
echo  Au revoir !
