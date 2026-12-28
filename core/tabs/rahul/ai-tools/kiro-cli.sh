#!/bin/sh -e

. ../../common-script.sh
. ./ai-common.sh

checkEnv --no-aur
installViaScript "Kiro CLI" kiro https://cli.kiro.dev/install
