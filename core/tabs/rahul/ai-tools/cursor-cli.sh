#!/bin/sh -e

. ../../common-script.sh
. ./ai-common.sh

checkEnv --no-aur
installViaScript "Cursor Agent" cursor-agent https://cursor.com/install
