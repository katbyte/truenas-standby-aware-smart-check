# Tests

`make test` builds the image and runs it against TrueNAS's real disk check, for every release listed. It needs docker and the network, and no TrueNAS.

| File | What it is |
|---|---|
| [releases.txt](releases.txt) | The TrueNAS releases to test against, and what should happen on each |
| [test-every-release.sh](test-every-release.sh) | The test itself. For each release it fetches iX's file, puts it in a stand-in NAS (a container), runs the image against it and checks the result |
| [test-sleeping-disk.py](test-sleeping-disk.py) | One check within that: runs TrueNAS's own function, as edited, to show a sleeping disk is asked the right way and raises nothing |
| [find-untested-releases.sh](find-untested-releases.sh) | Fails when iX have published a release that `releases.txt` does not list. Run weekly by `make test-upstream` |
