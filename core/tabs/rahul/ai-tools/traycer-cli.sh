#!/bin/sh -e

. ../../common-script.sh
. ./ai-common.sh

checkEnv --no-aur
installNpmGlobal "Traycer CLI" traycer @traycerai/cli
