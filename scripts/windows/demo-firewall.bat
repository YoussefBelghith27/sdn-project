@echo off
title [TERMINAL 2]  FIREWALL SDN  --  Ryu REST API  (OpenFlow 1.3)
color 0B

:MENU
cls
echo.
echo  =====================================================
echo    TERMINAL 2 : PARE-FEU SDN DYNAMIQUE
echo    Controleur Ryu  --  API REST  localhost:8080
echo  =====================================================
echo.
echo    [1]  BLOQUER   le ping  (installer regle DROP ICMP)
echo    [2]  DEBLOQUER le ping  (supprimer la regle DROP)
echo    [3]  Voir les flux OpenFlow actifs sur node1
echo    [Q]  Quitter
echo.
set /p CHOIX="  Votre choix : "

if /i "%CHOIX%"=="1" goto BLOCK
if /i "%CHOIX%"=="2" goto UNBLOCK
if /i "%CHOIX%"=="3" goto FLOWS
if /i "%CHOIX%"=="Q" goto END
goto MENU

:BLOCK
echo.
echo  ^>^>^> Installation de la regle DROP ICMP via Ryu REST...
echo.
docker exec ryu-controller curl -s -X POST -H "Content-Type: application/json" -d "{\"dpid\":1,\"priority\":200,\"match\":{\"dl_type\":2048,\"nw_src\":\"10.0.0.1\",\"nw_dst\":\"10.0.0.2\",\"nw_proto\":1},\"actions\":[]}" http://localhost:8080/stats/flowentry/add
echo.
echo  ========================================
echo   [BLOQUE] ICMP DROP installe (priority 200)
echo   --^> Observez Terminal 1 : ping s'arrete
echo  ========================================
echo.
pause
goto MENU

:UNBLOCK
echo.
echo  ^>^>^> Suppression de la regle DROP ICMP via Ryu REST...
echo.
docker exec ryu-controller curl -s -X POST -H "Content-Type: application/json" -d "{\"dpid\":1,\"priority\":200,\"match\":{\"dl_type\":2048,\"nw_src\":\"10.0.0.1\",\"nw_dst\":\"10.0.0.2\",\"nw_proto\":1}}" http://localhost:8080/stats/flowentry/delete_strict
echo.
echo  ========================================
echo   [DEBLOQUE] Regle DROP supprimee
echo   --^> Observez Terminal 1 : ping reprend
echo  ========================================
echo.
pause
goto MENU

:FLOWS
echo.
echo  ^>^>^> Flux OpenFlow actifs sur node1 (br-int) :
echo.
docker exec node1 ovs-ofctl -O OpenFlow13 dump-flows br-int
echo.
pause
goto MENU

:END
echo  Au revoir !
