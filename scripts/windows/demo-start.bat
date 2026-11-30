@echo off
title SDN — Lancement demo (2 terminaux)
cd /d "%~dp0"
echo.
echo  =====================================================
echo    PROJET SDN : Ryu + OVS + VXLAN
echo    Lancement de la demo firewall...
echo  =====================================================
echo.

echo  [1/3] Reset : suppression de toute regle DROP residuelle...
docker exec ryu-controller curl -s -X POST -H "Content-Type: application/json" -d "{\"dpid\":1,\"priority\":200,\"match\":{\"dl_type\":2048,\"nw_src\":\"10.0.0.1\",\"nw_dst\":\"10.0.0.2\",\"nw_proto\":1}}" http://localhost:8080/stats/flowentry/delete_strict >nul 2>&1
echo  [OK] Firewall reinitialise

echo  [2/3] Ouverture Terminal 1 (ping continu)...
timeout /t 1 /nobreak >nul
start "TERMINAL 1 - PING" cmd /c "%~dp0demo-ping.bat"

echo  [3/3] Ouverture Terminal 2 (controle firewall)...
timeout /t 1 /nobreak >nul
start "TERMINAL 2 - FIREWALL" cmd /c "%~dp0demo-firewall.bat"

echo.
echo  Les 2 terminaux sont ouverts. Bonne demo !
exit
