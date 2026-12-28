#!/bin/sh -e

. ../../common-script.sh
. ./ai-common.sh

checkEnv --no-aur
installNpmGlobal "Cline" cline cline
