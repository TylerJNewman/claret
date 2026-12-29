# Force the quit list failure

A throwaway experiment, not part of Claret and not for merging. It asks whether a delay makes the quit list test's rare failure happen on demand.

- The app is the one from pull request 78. The old test is from the commit before it.
- All apps in the lists are made up. This copy never passes a quit request on, so nothing real can be closed.
- `list` delays the stand-in list and Return inside the app. `reader` delays each message the test sends to the app.
- The rules in `run.py` were written before the first run.

## Round 2: take out the last timing guess

Round 1 left two gaps. The fixed test still fails when the list takes longer than its 0.4 s wait, and the broken copy was caught by earlier checks, so the target check was never shown to catch it alone.

`round2.py` runs the two checks alone, each two ways. `fixed` waits a set time. `steady` waits until the app has answered, for 5 s at most, then 0.3 s more so a wrong quit can still show.

Written before the first run:

- `steady` passes 10 of 10 on the good copy at every delay, for both checks.
- `fixed` fails "quits nothing" at least 8 of 10 when the list is 0.5 s late.
- "wrong app" copy: `steady` fails "chosen app" 5 of 5 at every delay, with a quit for the wrong app in the log.
- "no pause" copy: `steady` fails "quits nothing" 5 of 5 at every delay, with a quit in the log.
- Stop if `steady` misses any broken copy, fails once on the good copy, or 40 minutes pass.

Result: stopped by its own rule. `steady` missed both broken copies. The breaks were planted in rules these two moments do not use, and the slow list raced the app's own real look at the Mac, so the slow-list numbers do not judge the test.

## Round 3: does each check catch the rule it guards?

At that moment a Return already pressed is handled before the new list is shown. The "news first" copy swaps that order, so Return acts on a row nobody saw.

Written before the first run:

- Both checks, both ways, fail 5 of 5 on "news first", with a quit for the wrong app in the log.
- Both pass 5 of 5 on the good copy, leaving out runs marked "not set up".
- This is the last round. Whatever it shows is reported.

Result: every line above held. `steady` did no better than `fixed` here, so no change to Claret's test is proposed.
