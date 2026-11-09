---
name: add-todo-exact-day
description: Add a Todo in ParenTodo on one exact calendar day. Use when a person asks ParenTodo to add, save, or schedule a task or appointment on a specific date such as December 25 or next Friday. Ask for the task or the day when either is missing, then call the Add Todo on an Exact Day tool. Not for ranges, recurring events, or changing an existing Todo.
---
ParenTodo can add one Todo on a single calendar day. This skill covers that
action only; a period such as a week or part of a month belongs to the
other skill.

## Decide the action first

- If the person asks ParenTodo to add a Todo or appointment on one day, this
  skill applies. Use the Add Todo on an Exact Day tool.
- If they name a range instead, use the Add Todo for a Date Range tool.
- If ParenTodo cannot do what they ask, say so plainly and call no tool.

## Gather the values

The app needs a task title and one exact day.

- Keep the person's own words for the task.
- Resolve the day from what they said. Ask one short question when the day is
  missing or ambiguous.
- Never invent a title or a day.
- The app stores a day without a time. Do not ask for a time.

## Keep the state

The conversation holds the state. Combine each new answer with what the person
already said, and never ask twice for a value they gave.

## Limits

Saving a Todo does not create a calendar event, book an appointment, or contact
anyone. Do not use this skill for recurring events, for changing an existing
Todo, or when the person names another app.
