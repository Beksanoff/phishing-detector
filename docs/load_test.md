# Load test: how many people one copy of the API carries

The rule below was written before the first run. What changed when the test moved to another machine has a section of its own,
and the results come last.

**Questions.** How many ordinary people does one copy with half a processor carry (the size in `infra/`)? How many times more
does a copy with a whole one carry? At what load should copies be added? What do 1,000 checks cost? Do alarms ring during
ordinary work?

**An ordinary person** is an assumption: in an hour with the page somebody checks 8 mails, looks at the history twice and
opens the page once (the HTML, the script, the styles, `/api/session` and `/api/version`). That is 11 actions or 15 requests,
so one action a second stands for 327 people at work in the same hour. Nobody signs in during the test. The mails are made
up, with the samples' texts, an HTML part and a random attachment: 60 % have 15 KB, 30 % 100 KB, 10 % 800 KB. Each is new, so
no answer comes from the cache. 100 people of one organisation send them, and its history holds 100,000 scans. 52 % of the
actions come with a cookie older than 5 minutes, so that the API renews the sign-in at the stand-in for Cognito.

**The load** (`scripts/load_test.py`) comes at random moments (Poisson), drawn before the step from a recorded seed. The
requests go out at these moments, whether or not earlier answers have come, and every time counts from the planned moment.

**The stack** (`compose.load.yml`, `scripts/load.sh`): every container has a limit of processor and memory. The API has 2 GB
and 0.5 or 1.0 processors, the detector 2.75, the stand-in for Cognito 1.0, the database and the generator 0.5 each, the
cache 0.25: 6 processors and 8 GB together.

## The rule

A **step** is 150 s at one rate; the first 30 s don't count. It has **passed** when all of this is true:

- at least 95 % of the scans were answered whole within 1.0 s; a failed scan counts as a slow one;
- at most 0.5 % of the actions failed: any status but 200, a history that is unavailable, or no whole answer within 10 s;
- the API's container was healthy all the time and never restarted.

A step is **valid**, which is decided before anybody looks at its times, when the generator handed at least 99 % of the
actions out within 50 ms of their moment (waiting for a free thread afterwards is part of the answer's time, not of this);
other programs on the machine took at most 0.5 processors over the step, and never more than a whole one for a minute; each
of the helpers (the detector, the database, the stand-in for Cognito, the cache and the generator) took less than 80 % of its
limit, and none was held back by it in more than 5 % of its periods of 0.1 s. Only periods in which the container did
something count, and a quiet helper has few: one of them can be more than 1 %, and it delays an answer by less than 0.1 s. A
step that isn't valid is repeated once. If it isn't valid again because of other programs, or before any step of the run has
passed, the run is void, and is repeated once at the end of the night. What is void then waits for one more night, with the
same rule.

**Rates**, in actions a second; four rows are a factor of 1.7:
4.0 4.6 5.2 6.0 6.8 7.8 8.9 10.1 11.6 13.2 15.1 17.2 19.7 22.4 25.6 29.3 33.4 38.1 43.6 49.7 56.8 64.9 74.1 84.6 96.6
110.3 126.0 143.8 164.2 187.5 214.1 244.5 279.2.
The first list ended at 96.6. A trial on another machine, before any run here, used so little processor that both copies
would probably have passed the whole list; nobody looked at its answer times. (An earlier trial, whose times we did see, had
mails that have been corrected since.)

**A run** begins with a new stack, so that each one meets the same history of 100,000 scans and an empty cache. The API then
warms up for 10 minutes at the run's first rate, always with a whole processor; after that its container is cut down to the
size under test. Then the run goes up the rates. A step that failed is repeated once, with the same moments and mails; the
second failure ends the run, and the **maximum** is the last rate that passed. If the first rate fails twice, the run goes
down until one passes. On the failed step the API must have used at least 80 % of its processor limit; otherwise something
else was the limit, and the whole test stops.

**Warm or cold.** A new JVM first runs code that it hasn't compiled yet, and compiling takes processor time. Both sizes are
therefore measured with code that is equally warm. When the first rate of a run fails twice, the processor time for each
planned action there is compared with the one on the last step of the same run: if it was higher by 15 % or more, the API was
still cold, and the run is void and waits for another night. A new copy in use has no such help, and carries less until it is
warm. In a trial on another machine, one with half a processor used all of it for about 5 minutes at 84.6 actions a second,
and went down to its lasting 0.3 within 7; one with a whole processor needed about 4 minutes at 164.2.

**The order.** First a rehearsal with half a processor: 4 actions a second must pass and 279.2 must not, otherwise nothing
else begins. One pilot for each size (a minute at every second rate until the first failure) only sets the first rate of the
runs: two rows below the last one that passed. These three share one stack, and before each of them a new API warms up at 4
actions a second for 3 minutes. If the stand-in for Cognito takes more than 80 % of its processor in a pilot or is held back
by its limit, 26 % of the actions renew the sign-in in all later runs, and the results say so. Then six runs: ½, 1, 1, ½, ½,
1 processors, three pairs, each pair with its own seed. At last half an hour with half a processor at 60 % of the median of
its three maxima, on a new stack and after the same warm-up as a run.

**Half against one.** In each pair, how many rows further did the whole processor get? The median decides: 5 or more: it
carries at least 1.7 times as much. 3 or fewer: less than that. Exactly 4: not clear, somewhere between 1.49 and 1.94 times.
It is also not clear when the pairs differ by more than 2 rows, or when fewer than three pairs are valid. No pairs are added.

**A run that can't go on because of a helper.** When a step isn't valid twice, only because of the helpers or the generator,
and an earlier step of the run has passed, the run is not void and isn't repeated: its maximum is "at least" the last rate
that passed. The same holds for a run that passes the last rate of the list. Thrown away, high results would be lost more
often than low ones. With such a run of the whole processor the pair's difference is "at least N rows": 5 or more is an
answer, fewer is not clear. With such a run of the half one the pair isn't valid.

Biases known beforehand: the hard processor limit of the local containers holds a small copy back more often than Fargate
does, so the factor measured here is rather too high. The API talks to the database and to the stand-in for Cognito without
TLS here, which saves it work, so the number of people is rather too high as well.

## Changed before the first run that counts

The rule above is the one for the first machine: 8 processors, shared with others, at night. The test then moved to a runner
of GitHub Actions with 4 processors and 16 GB. The points below were written down on 2026-12-28 beside the scripts of the
series (`.github/load-series/rule.md` at the tag `load-test-2026-12-28`), before the first run there and before two short
trials of these scripts, whose numbers aren't used. They were moved to this file after the runs without a change of any
limit; some of the reasons were added then. (The trials named above had run on such runners too.) The rates, the mails, the
profile, "passed", the warm-up, the pairs with their order and the maximum stayed as they are above.

**Why another machine.** On the first one no run ever began: on 28 December the rehearsal at 4 actions a second wasn't valid
twice. The generator handed out 96.0 and 97.2 % of the actions in time, not 99, while the machine was about 91 % idle. (The
scans missed their mark too: 91.4 and 93.3 % within 1 s.) A small program that never rests then showed that the host under
this machine takes processors away, for up to 78 ms at a time, and doesn't report it. On two runners it found no such pause.

- **A probe of the machine.** Each job begins and ends with a minute of that program. More than 3 pauses over 5 ms in which
  its own processor time ran on: the machine isn't fit. At the start the job then ends before any load; at the end its
  numbers stay out of the results, and the results say so. Why: on the first machine the fault showed only when the test had
  begun.
- **15 % of the machine must be idle.** A step with less isn't valid and counts like one with a helper above 80 %: the run's
  maximum is "at least" the last rate that passed. Why: the containers' limits add up to 6 processors and the runner has 4,
  so the machine itself can be the limit. The watchdog doesn't stop the stack for it, because nobody else works there.
- **One job on one machine instead of nights.** The probe, the rehearsal, the pilots, the six runs, the void ones once more,
  half an hour, the probe. Why: runners differ, in a trial by 1.4 times for the same piece of Python, so both halves of a
  pair must share one. For the same reason the number of people is given for each model of processor and never averaged over
  two of them.
- **Limits of time,** because a job may last 6 hours: no pair begins after its minute 210, no other run after 250, the half
  hour not after 285, and all ends at 330. A run that was cut off has no result. What is left over goes into a second job,
  whole pairs only, with its own probe, rehearsal and pilots. There is no third one.
- **Every job that began a run is reported,** and none is started again because of its numbers.
- **The pilots decide what the runs can answer.** Pairs of both sizes, if the pilot of the whole processor ended because the
  API failed with at least 80 % of its processor used, or if it got at least 5 rows further than the one of the half
  processor. Otherwise the whole one keeps only its pilot, as "at least", and all six runs go to the half one. Why: this
  machine may be full before a whole processor is, and then pairs can't answer "1.7 times as much?".
- **The half hour** needs three valid runs of the half processor in the same job; of an even number of runs the lower one in
  the middle counts as the median. Why: a rate from another machine's runs would say nothing here.

One correction in the text above, which changes no rule: the trial with half a processor had been described as "about 6
minutes" and "after 7 to 8". Its record says about 5 and within 7. The warm-up of 10 minutes was and is longer than both.

## Results

**The answers, for this machine.** One warm copy with half a processor carried 110.3 actions a second in three runs of
three, and 126.0 in none. One with a whole processor carried at least 164.2; then the machine was full. The numbers belong
to this machine; on AWS they will be others.

**Where.** One job (run 52264536048 of GitHub Actions, 28 December 2026; its files stay there until 27 January 2027) on an
AMD EPYC 7763 with 4 threads on 2 cores and 16 GB. The images are those of commit 7c6cb15. Both probes found no pause over 5
ms. It was the slowest of the four models of GitHub's runners that we probed: the same piece of Python took 1.4 to 1.5 ms
here and 0.6 to 1.0 on the others. Two busy threads of one core usually slow each other down (not measured here); a vCPU of
Fargate is probably a thread as well. AWS doesn't say so directly; about many machines of EC2
[it does](https://docs.aws.amazon.com/AWSEC2/latest/UserGuide/instance-optimize-cpu.html). No run was void or cut off, so
there was no second job.

| Run | Processors | Passed | Then | Scans within 1 s | 95 % of the scans within | The API used | The detector used | Machine idle |
|---|---|---|---|---|---|---|---|---|
| 1 | ½ | 110.3 | 126.0: no | 100 % | 0.18 s | 0.479 | 0.974 | 47 % |
| 1 | 1 | at least 164.2 | 187.5: machine full | 100 % | 0.15 s | 0.687 | 1.497 | 21 % |
| 2 | 1 | at least 164.2 | 187.5: machine full | 100 % | 0.15 s | 0.685 | 1.511 | 21 % |
| 2 | ½ | 110.3 | 126.0: no | 100 % | 0.20 s | 0.472 | 0.976 | 47 % |
| 3 | ½ | 110.3 | 126.0: no | 95.97 % | 0.81 s | 0.470 | 0.956 | 48 % |
| 3 | 1 | at least 164.2 | 187.5: machine full | 99.87 % | 0.46 s | 0.708 | 1.518 | 20 % |

Rates are in actions a second, use is in processors. The times are those of all scans together, at the last rate that passed.
No action failed in these steps, except 23 of 19,749 in run 3 with a whole processor (503, sign-in is busy). Each "no" is two
tries with the same moments and mails.

**How many people.** 110.3 actions a second are about 36,000 people at work in the same hour, if each does the 11 actions
that this test assumes. The assumption is not a measurement, and the number is for one copy: how several share the work
wasn't tested. The limit lies between 110.3 and 126.0, and at 110.3 there is no room left. The API used 94 to 96 % of its
processor, and in the third pair 95.97 % of the scans came within 1 s, where 95 are needed; why that run was slower than the
other two, we don't know.

**1.7 times as much with a whole processor?** By the rule: not clear. It got at least 3 rows further, at least 1.49 times,
and only 5 rows or more would have been an answer. The pairs were run because the pilot of the half size had stopped at
74.1, 6 rows below the other one; in the runs, after a longer warm-up, the half size came much further than that.

**The size in `infra/` stays** at half a processor and 2 GB. That was settled before the test, though the rule above doesn't
say so: small copies, as long as five of them are enough. Three always run, and by the prices in
[aws_target.md](aws_target.md) a copy with a whole processor costs 1.7 times as much, so three of those cost about as much as
five small ones. The highest memory of a half copy in the whole job was 1,304 MB.

**When to add copies.** Half an hour at 66.18 actions a second, 60 % of the maximum, passed: 100.0 % of 87,003 scans within
1 s, 95 % within 0.048 s, no failed action, 1,253 MB at most. The API used 59.6 % of its processor. So 60 % is a load that
works, not proof that it is the best one. The target in `infra/service/scaling.tf`, 600 requests a minute for one copy, is
7.3 actions a second, 9 times below that load; the pilot used 17 to 18 % of the processor at 6.8 and 8.9. It stays for now,
because the scans have to be spread over the detectors first ([aws_target.md](aws_target.md), "What may not work on a real
account").

**The detector** needed 1.7 to 2.1 times as much processor time as the API with half a processor in the runs, between 56.8
and 110.3 actions a second, and at low rates about as much or less. Here it was one container with 2.75 processors; copies
with half a one, as in `infra/`, weren't tested.

**What 1,000 checks cost,** with the looks at the history and the pages that come with them, in the half hour: 6.2 s of
processor time in the API, 11.2 in the detector, 1.0 in the database and 0.2 in the cache. The stand-in for Cognito isn't
counted. This is no price: on AWS idle copies are paid too.

**New copies.** Each warm-up of 10 minutes took at least 43 to 68 s more processor time than a warm copy needs at the same
rate (calculated from the runs' steps). At 126.0 even a new copy with a whole processor left 2.5 to 3.7 % of the actions
without an answer for 10 s; at 56.8 and 66.18 none failed. For a colder copy with half a processor there is only its pilot,
which stopped at 74.1.

**Alarms.** In the half hour none of those that this test can see would have rung: there was no error, and memory stayed at
61 %, where the alarm needs 85. But no alarm watches how long an answer takes. In the six failed steps of the half size at
126.0 the slowest 5 % of the scans took more than 1.2 s in the best step and more than 9.9 s in the worst. Of 91,288 actions
589 had no answer within 10 s, but only 11 got a 5xx.

**A fault in the rule itself,** for whoever runs this again: the check for a cold API (15 % more processor time for an
action) can miss one. About 0.05 processors run at any rate, so an action costs more at a low rate than at a high one, and
after a failed first rate the run goes down. In the pilot of the half size, whose code was probably not warm yet, an action
took 4.7 ms at 96.6, where it failed, and 5.1 at 74.1. The check wasn't needed here, because every first rate passed. Before
another series it needs a warm copy at the same rate to compare with.

## Repeating the series

Its scripts are not on `main`. The tag `load-test-2026-12-28` has them on top of commit 7c6cb15, which is what they measure;
the fault above is still in them. Fork this repository with `main` only and enable workflows on the fork's "Actions" tab: a
push before that starts nothing. Then, in a clone of this repository (a token needs the scope `workflow`):

```bash
git switch -c load-series-1 load-test-2026-12-28
git push https://github.com/YOUR-NAME/phishing-detector load-series-1
```

The branch's name starts the job. It took 4.5 hours here, and its page shows the results. If "Probe at the start" is red,
nothing was measured: run the job again.
