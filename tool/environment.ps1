# Dot-source from this workspace to use the local SDKs without modifying system settings.
param([string]$Tools='E:\CreatorAgentTools')
$env:JAVA_HOME=Join-Path $Tools 'jdk'
$env:ANDROID_HOME=Join-Path $Tools 'android'
$env:ANDROID_SDK_ROOT=$env:ANDROID_HOME
$env:GRADLE_USER_HOME=Join-Path $Tools 'gradle'
$env:FLUTTER_SUPPRESS_ANALYTICS='true'
$env:Path="$Tools\flutter\bin;$Tools\jdk\bin;$Tools\android\platform-tools;$env:Path"

