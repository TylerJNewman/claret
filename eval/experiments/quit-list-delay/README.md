# Force the quit list failure

A throwaway experiment, not part of Claret and not for merging. It asks whether a delay makes the quit list test's rare failure happen on demand.

- The app is the one from pull request 78. The old test is from the commit before it.
- All apps in the lists are made up. This copy never passes a quit request on, so nothing real can be closed.
- `list` delays the stand-in list and Return inside the app. `reader` delays each message the test sends to the app.
- The rules in `run.py` were written before the first run.
