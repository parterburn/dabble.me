# Prompt generator: research notes

These notes explain why `instructions.md` and `examples.yml` look the way they do. The generator sees only the date, its own recent prompts and these files, never journal entries.

## What Dabble Me already asks

- The daily email asks one open question: "It's Tuesday, Nov 17. How was your day?" (`EntryMailer`).
- The Write page shows a random `Inspiration` (Question, Quote or Tip). The repo's seed rows are placeholders.
- Dabble Me's [journaling guide](https://dabble.me/how-to-start-journaling) has 70 short, concrete questions, grouped by the day, people, small details, gratitude, work, hard days, looking back and kids. Its first week starts with "Write one sentence about today." I found no dabble.me blog with more prompts.

## What came before

- OhLife emailed "How did your day go?" every evening, with a "Remember this?" entry from the past ([Cool Tools](https://kk.org/cooltools/oh-life/)). Dabble Me replaced it.
- Day One shows one [daily prompt](https://dayoneapp.com/guides/daily-writing-prompts/) that changes every 24 hours and can be shuffled. It also keeps a [550+ prompt list](https://dayoneapp.com/blog/journal-prompts/) sorted by topic.
- The [Five Minute Journal](https://intelligentchange.com/blogs/news/the-five-minute-journal-questions) asks the same questions each day: "I am grateful for…" and "What would make today great?", then an evening review.

## Evidence on what works

- **Specific beats abstract.** Thinking concretely lowered emotional reactivity, and thinking abstractly raised it ([Watkins, Moberly & Moulds 2008](https://pmc.ncbi.nlm.nih.gov/articles/PMC2672048/)). Asking "why" helped only when people stepped back and stayed concrete ([Kross, Ayduk & Mischel 2005](https://pubmed.ncbi.nlm.nih.gov/16137257/)). So the prompts ask for a moment or a detail, and prompts for hard days ask what happened, not why.
- **Good things, briefly.** Writing down what went well and why lifted happiness ([Seligman et al. 2005](https://pubmed.ncbi.nlm.nih.gov/16045394/)), though a [replication](https://pubmed.ncbi.nlm.nih.gov/24469930/) found smaller effects.
- **Not gratitude every time.** Counting blessings once a week helped, but three times a week did not, perhaps because the habit went stale ([Lyubomirsky et al. 2005](https://sonjalyubomirsky.com/wp-content/uploads/2024/07/Lyubomirsky-Sheldon-Schkade-2005.pdf), [APA summary](https://www.apa.org/monitor/oct06/key)). This is why the prompts rotate through eight kinds.
- **Deep emotional writing is a different exercise.** Pennebaker's method asks for 15–20 minutes on an upsetting experience. People often feel low for an hour or two afterwards, and it may not suit people with severe trauma ([Berkeley GGIE](https://ggie.berkeley.edu/practice/expressive-writing)). A one-click button shouldn't spring that on anyone, so the instructions rule out trauma and worst-memory prompts.
- **Small wins count.** In Amabile's diary study of 238 people, small steps forward shaped how they felt about their day ([HBS Working Knowledge](https://www.library.hbs.edu/working-knowledge/how-small-wins-unleash-creativity)).

## Choices that follow

Each prompt is one short question about today, in plain words. It assumes nothing about the person's life, season or time of day. It rotates through eight kinds and avoids its own recent prompts.
