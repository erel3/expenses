# Expenses

What was spent, on the iPhone and the Mac, read from the notifications your bank sends and the
statements it issues. Nothing leaves your devices except through your own iCloud.

- **Capture**: a Shortcuts automation hands every bank notification to the app's Log Payment
  action (works locked); statement PDFs (Kaspi Gold, Freedom; Russian, Kazakh or English) are
  imported and replace the notifications for the days they cover, checked against the bank's
  own totals.
- **Payments**: by month and day, category chips, search over every month, a To Review card for
  new shops and own-card questions; a payment opens with its shop's history.
- **Categories, subscriptions, notifications**: spending per category, charges that repeat and
  what comes next, every notification and the rule that read it (teach a rule for a new format).
- **Widget** on both: today and this month, by category, the latest payments, the next charge.
- **One parser** in Swift (`ExpensesParser`), the same on both devices; every correction is a
  line appended to your iCloud, so the devices always agree.

## Build

Requires Xcode (Swift 6) and [just](https://github.com/casey/just).

```sh
just test      # unit, golden and render tests
just app       # signed dist/Expenses.app with the widget inside
just install   # replace /Applications/Expenses.app and register the widget
```

Signing uses a Developer ID; set `CODESIGN_ID` to your own identity.
