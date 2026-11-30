@echo off
title [TERMINAL 1]  PING CONTINU node1 -^> node2 via VXLAN
color 0A
echo.
echo  =====================================================
echo    TERMINAL 1 : PING CONTINU via tunnel VXLAN
echo    node1  ----VXLAN----  node2
echo  =====================================================
echo.
echo  Observe : les reponses apparaissent quand le pare-feu
echo  est OUVERT, et disparaissent quand il est BLOQUE.
echo  ----------------------------------------
call "%~dp0..\..\sdn.cmd" ping
