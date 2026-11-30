@echo off
title [TERMINAL 1]  PING CONTINU  node1 ^(10.0.0.1^) -^> node2 ^(10.0.0.2^)
color 0A
echo.
echo  =====================================================
echo    TERMINAL 1 : PING CONTINU via tunnel VXLAN
echo    node1  (10.0.0.1)  ----VXLAN----  node2 (10.0.0.2)
echo  =====================================================
echo.
echo  Observe : les reponses apparaissent quand le pare-feu
echo  est OUVERT, et disparaissent quand il est BLOQUE.
echo.
echo  Demarrage du ping...
echo  ----------------------------------------
docker exec node1 ping 10.0.0.2
pause
