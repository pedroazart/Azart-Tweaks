@echo off
title Azart Tweaks
if not exist "%~dp0Azart_Tweaks.ps1" (
    echo.
    echo  Nao encontrei o Azart_Tweaks.ps1 ao lado deste arquivo.
    echo  Extraia TODO o conteudo do .zip para uma pasta antes de executar
    echo  ^(botao direito no .zip ^> Extrair tudo^). Nao execute de dentro do zip.
    echo.
    pause
    exit /b 1
)
powershell.exe -NoProfile -ExecutionPolicy Bypass -File "%~dp0Azart_Tweaks.ps1"
if errorlevel 1 (
    echo.
    echo  O PowerShell terminou com erro ^(codigo %errorlevel%^). Se o Windows bloqueou o script,
    echo  clique com o botao direito no .zip original ^> Propriedades ^> Desbloquear, e extraia de novo.
    echo.
    pause
)
