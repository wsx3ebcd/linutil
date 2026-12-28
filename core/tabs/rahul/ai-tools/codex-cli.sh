#!/bin/sh -e

. ../../common-script.sh
. ./ai-common.sh

checkEnv --no-aur
installNpmGlobal "OpenAI Codex CLI" codex @openai/codex
