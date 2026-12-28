#!/bin/sh -e

. ../../common-script.sh
. ./ai-common.sh

checkEnv --no-aur
installViaScript "OpenCode CLI" opencode https://opencode.ai/install
