param(
    [ValidateSet('full','deps','verify-sources','bootloader','kernel','rootfs','emmc','update','verify','all','firmware','package')]
    [string]$Target = 'full'
)
$ErrorActionPreference = 'Stop'
wsl.exe -d Ubuntu-24.04 --cd "$PSScriptRoot" --exec bash ./build.sh $Target
exit $LASTEXITCODE
