#!/bin/sh -e

. ../../common-script.sh
. ./ai-common.sh

checkEnv --no-aur
installNpmGlobal "Gemini CLI" gemini @google/gemini-cli
