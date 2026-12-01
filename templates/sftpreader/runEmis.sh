#!/bin/bash
# demo3's runEmis.sh: the SFTP Reader for instance EMIS (Dev-Populate.sql's instance). See run.sh.
exec "$(dirname "$0")/run.sh" EMIS "$@"
