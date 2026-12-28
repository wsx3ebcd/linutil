#!/bin/sh -e

. ../common-script.sh
. ./rahul-common.sh
. ./rahul-flow.sh

checkEnv --no-aur
chooseMachine
sudoOnce
stepDwmTitus
stepMachine "$RAHUL_KIND"
stepProfile "$RAHUL_KIND"
finish
