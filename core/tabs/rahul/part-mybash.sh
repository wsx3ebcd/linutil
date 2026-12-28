#!/bin/sh -e

. ../common-script.sh
. ./rahul-common.sh
. ./rahul-flow.sh

# Servers get mybash only, so there is no machine question here.
checkEnv --no-aur
detectMachine
stepMybash "$RAHUL_DETECTED"
finish
