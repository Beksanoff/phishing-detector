# Machine-learning models next to the rules: what was tried

**Question.** The rules miss much of the phishing in public collections (README, "Evaluation"). Can a model beside them
find more of it without raising false alarms on ordinary mail?

**Answer.** The application has only the rules: none of the models went in. Two that we trained raised too many false
alarms on a mailing list they hadn't seen, a ready-made one on notifications, and so did three of the four ways in which
we asked two language models; a trial this small can't show that the fourth is good enough.

## How it was tested

- **The rule for stopping was written before each of the three experiments, and each ran once:** on 2026-12-14,
  2026-12-15 and 2026-12-28. Before them came a draft with TF-IDF on 2026-12-11. It ran three times and printed the
  test's numbers each time, so when the first rule was written we knew how TF-IDF behaves on the mailing list that this
  rule uses.
- **The limit for false alarms is 2.28 %.** It is twice the share of ordinary mail from 2002 that the model Horizon
  raised when its threshold was chosen: 33 of 2,900. For the two other models of the first experiment it was worked out
  in the same way: 2.41 % (granite) and 2.55 % (TF-IDF).
- **A model is stopped when even the lower end of the 95 % interval (Wilson) lies above the limit.** With few mails few
  alarms are enough: three of 43 templates, three of 33, three of 30. In the third experiment the three must also come
  from at least two projects or two senders.
- **"The rules" are not the same everywhere.** In the first two experiments they run without the signals that only tell
  the collections' eras apart, as in the README's main table; in the third with all signals, as in the application. The
  application calls a mail suspicious from 25 points and phishing from 50. "The rules miss it" means fewer than 25.
- **"Raised"** means that the model made the verdict worse: from nothing, or from suspicious, to phishing.
- **Not published:** the code of these experiments with the list of the 43 templates, the 100 invented mails and the
  prompts. So nobody can repeat these numbers from this repository, or check that the rules for stopping were written
  first.

The models, each under the conditions in which it was tried. A result belongs to these conditions, not to the model as
such.

| Model | Revision | Conditions |
|---|---|---|
| TF-IDF with logistic regression | our own | trained by us on the public collections; text with quotes, list footers, links and addresses masked |
| ibm-granite/granite-embedding-small-english-r2 | 2ab6fa8e | its vectors, ready-made, with a logistic regression trained by us; the same masked text |
| Horizon-Labs/phishing-scam-detector-base ("Horizon") | a2fb6db4 | ready-made; a threshold of 0.42 on its fraud score, chosen by us on mail from 2002 (its card gives 0.5 as the default and advises a higher one against false alarms); reads the first 384 tokens |
| gpt-oss-safeguard-20b by OpenAI ("safeguard") | 2348ad3b | a 4-bit file made by lmstudio-community, not by OpenAI; medium reasoning; temperature 0; one wording for each way |
| Gemma 4 26B-A4B by Google ("Gemma") | d1c082be | Google's 4-bit file; reasoning off; temperature 0; one wording for each way |

## First experiment: three models on public collections

Each model could only add to the rules, never take an alarm back. A fourth,
[cybersectony/phishing-email-detection-distilbert_v2.4.1](https://huggingface.co/cybersectony/phishing-email-detection-distilbert_v2.4.1),
ran for comparison only and got no outcome, because it had seen mail of the SpamAssassin collection in its training.

- **Phishing found.** The rules missed 167 of the 379 phishing mails of the held-out test (README, "Evaluation").
- **Ordinary mail raised.** The 2,843 mails are the whole of one technical mailing list, users@tomcat.apache.org, from
  January 2024 to October 2025. No model was trained and no threshold chosen on it; only the masking had partly been
  fitted to its words, if anything in favour of the two trained models. It says nothing about notifications or private
  mail.

| Model | Found, of the 167 | Raised, of 2,843 | Of these, not flagged by the rules | Limit | Outcome as printed |
|---|---|---|---|---|---|
| TF-IDF | 162 | 186 (6.5 %) | 176 | 2.55 % | stop |
| granite | 157 | 204 (7.2 %) | 197 | 2.41 % | stop |
| Horizon | 71 | 5 (0.2 %) | 5 | 2.28 % | success |

- "Success" needed two things: the share of raised mails within the limit even at the upper end of the interval, and at
  least a tenth of the 379 newly found (missed by the rules) even at the lower end. All three met the second.
- TF-IDF ran as a control and its stop was expected. If it had not been stopped, no outcome of this experiment would
  have counted.
- On ordinary test mail from 2002, the kind they were trained on, each of the two trained models raised only 10 of
  1,250. Our explanation, which isn't proved: a part of what they learned is where a mail comes from, not whether it is
  phishing.
- The two trained models learned from other mails of the same phishing collection, so 162 and 157 say little about other
  phishing. Horizon's 71 may be too high too, if this collection got into its training. Beside the rules with all
  signals TF-IDF added 87, granite 84 and Horizon 31.
- Horizon wasn't taken at once: a mailing list doesn't test notifications, and the model's own card warns of false
  alarms on them. That is what the second experiment was for.

## Second experiment: Horizon on real notification templates

43 templates of notifications (sign-in codes, password resets, address confirmations, a failed payment) from five
open-source projects, filled in by us with made-up values. Three raised ones were enough for a stop. Horizon raised 13
and was **stopped**.

| Project | Templates | Raised |
|---|---|---|
| supabase/auth | 13 | 10 |
| pennersr/django-allauth | 8 | 2 |
| mailgun/transactional-email-templates | 3 | 1 |
| ory/kratos | 10 | 0 |
| ActiveCampaign/postmark-templates | 9 | 0 |
| All | 43 | 13 (30 %) |

- Ten of the 13 are short templates of one project, so 30 % is no rate for notifications in general.
- The rules themselves call 10 of the 43 suspicious. Three of Horizon's 13 are among these, so the third experiment,
  which leaves them out, shows 10 of 33 for it.
- **A higher threshold,** counted after the experiments from the saved scores: at the card's 0.5 Horizon raises 9 of the
  43 and at 0.6 five, still a stop; at 0.7 one, with two more just below, but then it finds 30 of the 58 phishing mails
  of the third experiment instead of 40. This changes no outcome: a threshold chosen in this way would have to be tested
  on new mails.
- The same run also read the collection PhishPLENS, for description only. Horizon raised 9 of its 135 real ordinary
  mails and none of the 111 that its authors wrote. We give no share of its phishing found, because the harmful links
  and attachments were removed from it. None of this had a part in the outcome.

## Third experiment: two language models, each asked in two ways

Each model was asked for a **verdict** (should the reader be warned?) and, apart from that, **seven yes/no questions**,
for example whether the mail asks for a password or a code, and whether the sender's domain fits the company. A fixed
rule of ours turned six of the seven answers into a warning: if the mail asks for a secret, or if it asks for a payment
or an action and, besides, the sender or a link doesn't fit or the mail calls for secrecy or a way round the usual. The
mails: the 43 templates and 100 invented ones.

| Way | Outcome | False alarms, of 33 templates | False alarms, of 30 plain ordinary mails | Caught, of 58 phishing mails (English, Polish: of 24 each; the other 10 in German, Spanish and French) |
|---|---|---|---|---|
| safeguard, verdict | **stopped** | 3, from 2 projects | 0 | 39 (17, 15) |
| safeguard, questions | **stopped** | 4, from 3 projects | 1 | 32 (17, 11) |
| Gemma, verdict | **stopped** | 0 | 3, from 2 senders | 56 (22, 24) |
| Gemma, questions | **not stopped** | 0 | 0 | 34 (15, 13) |
| for comparison: the rules alone | | 0, by the choice of the mails | 0 | 0, by the choice of the mails |
| for comparison: Horizon | | 10 | 0 | 40 |
| for comparison: "a hyphen in a domain" | | 0 | 12 | 25 |

The last row warns on every hyphen in the domain of the sender or of a link. It shows that this chance mark of our
invented mails says little: 12 of 30 ordinary mails have it, and 25 of 58 phishing mails.

A way could also be stopped for catching too little: fewer than 29 of the 58, or fewer than 12 of the 24 in English or
in Polish, with one exception for the questions. That decided none of these outcomes; the false alarms did.

- **Where 33, 58 and 30 come from.** Only mails that the rules let through can show what a model adds. The rules
  themselves call 10 of the 43 templates suspicious, which leaves 33. Of 60 invented phishing mails they let 58 through.
  Of 40 invented ordinary mails 30 are plain and counted; 10 hard ones were only printed.
- **Gemma's verdict went wrong in one clear pattern.** It warned on all six ordinary mails that link to a partner which
  the mail names, such as a parcel firm (three plain ones, three hard ones), and on none of the other 34. These are
  three situations by one author, so how often this happens in real mail is unknown. The templates never link to another
  company, so 0 of 33 says nothing about this. The three alarms that decided are one shop in three languages; it counts
  as two senders only because a random draw of ours gave one of the mails another domain. With one sender the rule would
  not have stopped this way.
- **"Not stopped" doesn't mean "good enough".** 24 of the 34 catches come from a single question, whether the mail asks
  for a secret. By their author's notes none of the 30 plain mails holds what sets the rule off, and in the templates
  the sender and the links always fit. So almost only a wrong answer could raise a false alarm, and this way was hardly
  tested for them. And none among 33 still allows a true rate of up to 10.4 %.
- **Why that way isn't used either.** This trial could only stop a way. To show a rate below 2.28 % takes at least 165
  ordinary mails without a single false alarm, and we found no public collection of modern notifications and private
  mail that is large enough. So it isn't tested further and doesn't go into the application.
- **One difference is of our making.** The templates carry no results of the mail server's checks ("not available"),
  while all the invented mails pass them. That could only work against the two language models. By the rule the outcomes
  stay, but it may have played a part in safeguard's false alarms on the templates.

## How to read these numbers

- The same language model wrote the 100 invented mails, the prompts, the questions and the rule behind them, which
  favours the two models tried. The phishing among the mails was written to get past the rules, so the shares caught
  don't carry over to real mail, neither the models' nor the rules'.
- No native speaker has read the mails in Polish, German, Spanish and French.
- We filled in the templates. A real service's mail can look different, and the originals are public, so the models may
  know them.
- The rules of the application weren't changed because of these experiments.

## Sources and licences

Only counts are published here; nothing of these works is passed on.

| What | Version | Licence |
|---|---|---|
| [Horizon-Labs/phishing-scam-detector-base](https://huggingface.co/Horizon-Labs/phishing-scam-detector-base) | a2fb6db4 | Apache-2.0 |
| [ibm-granite/granite-embedding-small-english-r2](https://huggingface.co/ibm-granite/granite-embedding-small-english-r2) | 2ab6fa8e | Apache-2.0 |
| [cybersectony/phishing-email-detection-distilbert_v2.4.1](https://huggingface.co/cybersectony/phishing-email-detection-distilbert_v2.4.1) | 6724dec1 | Apache-2.0; its training data has no licence |
| [gpt-oss-safeguard-20b, file by lmstudio-community](https://huggingface.co/lmstudio-community/gpt-oss-safeguard-20b-GGUF) | 2348ad3b | Apache-2.0 |
| [Gemma 4 26B-A4B, 4-bit file by Google](https://huggingface.co/google/gemma-4-26B-A4B-it-qat-q4_0-gguf) | d1c082be | Apache-2.0 |
| [llama.cpp](https://github.com/ggml-org/llama.cpp), which ran the last two | b13342 | MIT |
| [pennersr/django-allauth](https://github.com/pennersr/django-allauth) | 54d51889 | MIT |
| [ory/kratos](https://github.com/ory/kratos) | b86338da | Apache-2.0 |
| [ActiveCampaign/postmark-templates](https://github.com/ActiveCampaign/postmark-templates) | fa73527a | MIT |
| [mailgun/transactional-email-templates](https://github.com/mailgun/transactional-email-templates) | e05e59e8 | MIT |
| [supabase/auth](https://github.com/supabase/auth) | 3272cc4d | MIT |

- PhishPLENS by A. Rząca, W. Matuszyński, Ł. Faber and K. Faber, [Zenodo 23579138](https://zenodo.org/records/23579138),
  version 1.0, [CC BY 4.0](https://creativecommons.org/licenses/by/4.0/).
- The phishing and the ordinary mail of the first experiment are those of the README, "Data sets": the Nazario phishing
  corpus by Jose Nazario (CC BY 4.0), the SpamAssassin public corpus and the archive of users@tomcat.apache.org (both
  without a licence for reuse).
