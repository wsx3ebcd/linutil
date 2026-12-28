#!/bin/sh -e

. ../../common-script.sh
. ./ai-common.sh

checkEnv --no-aur
installUvTool "OpenHands CLI" openhands openhands
