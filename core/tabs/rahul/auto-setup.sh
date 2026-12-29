#!/bin/sh -e

. ../common-script.sh
. ./rahul-common.sh
. ./rahul-flow.sh

checkEnv --no-aur
chooseMachine
sudoOnce
stepDwmTitus
stepHostname
stepDell5820
stepLightdm
stepMachine "$RAHUL_KIND"
stepProfile "$RAHUL_KIND"
case "${RAHUL_MYBASH:-}" in
    yes) install_mybash=0 ;;
    no) install_mybash=1 ;;
    *) askYesNo "Install mybash?" y && install_mybash=0 || install_mybash=1 ;;
esac
if [ "$install_mybash" = 0 ]; then
    stepMybash "$RAHUL_KIND"
fi
stepLogin
stepChecks
finish
