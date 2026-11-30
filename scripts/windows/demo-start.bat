@echo off
title SDN - Lancement demo (2 terminaux)
cd /d "%~dp0..\.."
echo.
echo  =====================================================
echo    PROJET SDN : Ryu + OVS + VXLAN
echo    Lancement de la demo firewall...
echo  =====================================================
echo.
echo  [1/3] Reset : suppression de toutes les regles du firewall...
docker exec ryu-controller python /tools/fwctl.py flush
if errorlevel 1 (
  echo  [KO] Le lab ne tourne pas. Lancez d'abord :  sdn setup
  pause
  exit /b 1
)

echo  [2/3] Ouverture Terminal 1 (ping continu)...
start "TERMINAL 1 - PING" cmd /k "%~dp0demo-ping.bat"

echo  [3/3] Ouverture Terminal 2 (controle firewall)...
start "TERMINAL 2 - FIREWALL" cmd /k "%~dp0demo-firewall.bat"

echo.
echo  Les 2 terminaux sont ouverts. Bonne demo !
exit /b 0
