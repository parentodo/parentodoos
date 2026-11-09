---
name: fuzzy-period-capture
description: Add a Todo with a schedule in ParenTodo. Use when a person asks ParenTodo to add, save, or schedule a task or appointment on a day or over a period such as a week or part of a month. Ask for any missing task or schedule, then call the matching tool. Not for recurring events, for changing an existing Todo, or when the person names another app.
---
ParenTodo can add one Todo with a schedule. This skill decides whether the
person's request maps to that action and, when it does, collects the values
the app needs.

## Decide the action first

Read the request and decide what the person wants ParenTodo to do.

- If they ask to add a Todo or appointment with a date or a period, this skill
  applies. Use the Add Todo for a Date Range tool for a period, or the Add Todo
  on an Exact Day tool for one day.
- If ParenTodo cannot do what they ask, say so plainly and call no tool. Do not
  reshape an unsupported request into a Todo.

## Gather the values

The app needs two values: a task title and a schedule.

- Keep the person's own words. Do not translate the request and do not rewrite
  a period into digits.
- When a value is missing, ask one short question for the missing value, in the
  person's language, and stop there.
- When both values are known, call the tool once.
- Never invent a title, a date, or a year the person did not give.

## Keep the state

The conversation holds the state. Each new answer adds to the request you
already have: combine it with what the person said before instead of starting
over, and never ask again for a value they already gave.

## Limits

Saving a Todo records a schedule in ParenTodo. It does not create a calendar
event, book an appointment, contact anyone, or create a reminder.

Do not use this skill for recurring events, for changing an existing Todo, or
when the person names another app. Follow that choice and do not copy the Todo
into ParenTodo.
