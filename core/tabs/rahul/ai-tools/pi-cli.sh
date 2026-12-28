#!/bin/sh -e

. ../../common-script.sh
. ./ai-common.sh

checkEnv --no-aur
installViaScript "Pi CLI" pi https://pi.dev/install.sh sh
