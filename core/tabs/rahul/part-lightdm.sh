#!/bin/sh -e

. ../common-script.sh
. ./rahul-common.sh
. ./rahul-flow.sh

checkEnv --no-aur
sudoOnce
stepLightdm
finish
