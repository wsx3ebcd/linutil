#!/bin/sh -e

. ../../common-script.sh
. ./ai-common.sh

checkEnv --no-aur
installViaScript "Kilo CLI" kilo https://kilo.ai/cli/install
