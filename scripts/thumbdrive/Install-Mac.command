#!/bin/bash
# Double-click this on a Mac. It installs Moli Beans from the thumb drive.
cd "$(dirname "$0")"
/bin/bash "./mac/install-mac.sh"
status=$?
echo
if [[ $status -eq 0 ]]; then
  echo "You can close this window."
else
  echo "Install did not finish. The message above says why."
fi
echo "Press Return to close."
read -r _
exit $status
