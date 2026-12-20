@echo off
rem Rebuilds downloadReport\ExecuteAnonymous.class from src and puts it into ..\ExecuteAnonymous.jar
rem (the other classes in the jar - downloadReport.class, org.json.simple - stay as they are).
rem Needs JDK 9 or newer; --release 7 keeps the jar running on Java 7+, like the original.
setlocal
cd /d "%~dp0"
if exist build rmdir /s /q build
mkdir build
javac --release 7 -Xlint:-options -encoding UTF-8 -cp ..\ExecuteAnonymous.jar -d build src\downloadReport\ExecuteAnonymous.java || goto :error
jar uf ..\ExecuteAnonymous.jar -C build downloadReport || goto :error
rmdir /s /q build
echo OK: ..\ExecuteAnonymous.jar updated
exit /b 0
:error
echo BUILD FAILED
exit /b 1
