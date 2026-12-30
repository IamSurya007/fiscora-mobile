# Fiscora Release Notes - v1.4.2+12

## 🐛 Bug Fixes

- **HDFC card payments made by UPI are now captured.** Messages that start "Txn Rs.54.00" were ignored.
- **Scan SMS no longer ticks payments you may already have.** If the same amount is already saved around the same time, it is marked as a possible duplicate and left unticked.


# Fiscora Release Notes - v1.4.1+11

## 🐛 Bug Fixes

- Removed the blurred band above the bottom nav bar. Cards now show clearly as they scroll behind it.


# Fiscora Release Notes - v1.4.0+10

> Needs the `fiscora-api` release with account restore, which is already live.

## ✨ New

### 🎨 New Look
- **Every screen is redesigned:** cleaner cards for transactions, loans, investments and budgets, a simpler Profile, and a slim rounded nav bar with four tabs. Profile now opens from your picture on Home.
- **Quicker forms.** Add an expense with an amount, a category and Save. Forms stay open if saving fails and ask before you lose changes.

### ↩️ Undo and Restore
- **Deleted something by mistake?** You have 8 seconds to tap Undo.
- **Bring back a removed account** with its transactions: Home › Accounts › *Add* › *Restore a removed account*.

## 🐛 Bug Fixes

### 🔄 Sync
- The app syncs when you reopen it, and you can pull down to refresh.
- Changes upload in small batches, so a long queue no longer holds up everything behind it.
- Editing something several times before it syncs keeps your latest change.
- Entries added on the web now appear on the phone.

### 🏦 Accounts
- Setting a balance on a removed account now tells you, instead of appearing to save.
- Editing an account no longer clears details that were set on the web.

### 📱 Display
- The status bar no longer stays white after you open the chat.


# Fiscora Release Notes - v1.3.0+9

> Deploy the matching `fiscora-api` (business cards, month review) before or with this release.

## ✨ New

### 📇 Business Card
- **Share your contact details by QR code, contact file or link.** Find it in Profile › *Business card*. It starts from your business profile, and you can pick a colour.
- The link is off until you turn it on.

### 📅 Month in Review
- A month in progress is compared with the same days of last month, not the whole month.
- Shows your average spend per day and the days you spent nothing.

## 🐛 Bug Fixes

### 🔒 Sign Out
- **Sign out is instant.** Clean-up no longer keeps you waiting.

### 🧮 Totals
- **Every screen now adds up the same way.** Transfers, business entries and items marked "don't count" no longer change personal totals.
- Budgets show spending outside your budgets separately.

### 💬 SMS Import
- Reworked how bank messages are read: amounts, merchants, accounts and balances.

### 📱 Layout
- Screens no longer overflow on small phones or with large text, and long amounts shrink to fit.


# Fiscora Release Notes - v1.2.0+8

> Deploy the matching `fiscora-api` (database migrations, transactional sync batches) before or with this release.

## ✨ New

### 📲 UPI App Capture
- **Payments made in UPI apps are captured from their notifications.** Turn it on in Profile › *UPI App Capture* and allow notification access when Android asks.
- Captured payments land in the review inbox, labelled **UPI APP**, so you can keep, edit or delete them.
- It's off until you allow notification access. Only notifications from UPI apps that mention a rupee amount are read.

## 🐛 Bug Fixes

### 🔄 Sync
- **See changes that didn't sync.** Changes the server refused are listed with the reason, and you can retry or discard each one.
- Sync gives up after 15 seconds when the server is slow, and stops trying once it's unreachable, instead of hanging.
- Deleting a record on another device while it has unsynced edits here now raises a conflict instead of losing the edits.
- A record that can't be read no longer stops the rest of the download.
- Changes the server keeps refusing stop retrying after 10 failures.


# Fiscora Release Notes - v1.1.1+7

> Deploy the matching `fiscora-api` (AI assistant fixes) before or with this release.

## 🐛 Bug Fixes

### 🔒 Sign Out
- **Sign out works again.** The app could stay on your data after tapping Sign Out; it now always returns to the login screen.
- Sign out no longer hangs when you're offline or the server is slow. Each clean-up step has a time limit, and sign-out finishes even if one of them fails.

### 🏦 Accounts Detected from SMS
- **No more accounts you don't own.** The app used to create an account for any SMS that mentioned a bank or a masked number. That included the account you paid *to*, masked phone numbers, and banks that were only named in the text. Now:
  - The bank comes from the SMS sender (e.g. `JM-HDFCBK-S`), not from words in the message.
  - Only your own account digits are used ("from your A/c XX1234"). Payee accounts, masked mobile numbers and reference numbers are ignored.
  - A new account is created only when both the bank and your account's last digits are known.
  - SMS that can't be matched to an account go to one **Unassigned (from SMS)** account, which you can sort from the review inbox.
  - Promotional (`-P`) senders are no longer read.
  - The same account masked as xx234 and xx1234 is treated as one.
- **Remove an account.** Open an account and tap ⋮ › *Remove account*. You can keep its transactions (they move to Unassigned) or delete them with it. An account detected from SMS that you remove is not created again.

### 🤖 AI Assistant
- Monthly averages use completed months only, and the current month is shown as month-to-date. Before, an average taken early in the month came out far too low.
- Dates and "due in N days" use Indian time.
- Loans show what you still owe after repayments, plus EMI amount and next due date.
- Credit card balances are treated as money owed, not money you have.
- Income is included, and the assistant is told never to invent figures such as your salary.
- Only knowledge articles the answer actually uses are cited.
- Empty or cut-off AI replies are retried with the backup provider instead of being shown.
- Error messages no longer show technical details.
- Questions about your own money are still answered when the article search is down.
- Longer wait before timing out, so follow-up questions keep the conversation's context.
- Clear messages when you send questions too quickly or a question is too short.

---

# Fiscora Release Notes - v1.1.0+6

> Requires the matching `spendly-service` release: deploy the backend first.

## 🚀 Features & Enhancements

### 🏷️ Categories Revamp (Fold-style)
- **New category list**: 18 parent categories (Food & Drinks, Groceries, Housing, Bills & Utilities, Transport, Shopping, Health, …, Income, Transfers) with subcategories, replacing the flat list of 49.
- **Icons and colours**: every category has a Phosphor icon on a tile tinted with its colour, shown on transactions, budgets and filters.
- **New category picker**: search, Expense / Income / Transfer tabs, a Recent row, parent grid that opens subcategory chips, and "+ New" to create one on the spot.
- **Custom categories**: Profile › Categories lets you add categories and subcategories, rename, recolour, hide and reorder them, and delete custom ones (their transactions move to a category you choose). Synced across devices and the web.
- **Budgets per category**: budget cards show the category icon and the top subcategories you spent on.
- **Filters**: pick a category, then narrow to a subcategory.
- **Smarter auto-categorisation** of SMS merchants (e.g. HPCL is now Fuel, not Gas). A merchant is only remembered when you pick its category yourself.
- Existing transactions, budgets and merchant rules are moved to the new categories automatically.

### 🤖 AI Assistant
- **Chat history**: conversations are saved. Use the clock icon to reopen, rename or delete past chats, and the new-chat icon to start fresh.
- **Follow-up questions** work ("and the second one?"): the assistant sees earlier messages in the chat.
- **Knows each loan and investment**: ask about a specific loan (due date, interest, days overdue) or investment (amount put in so far, maturity value, time left).
- **Cleaner chat layout**: answers use the full screen width, less padding, and tables scroll sideways instead of being squeezed.

## 🐛 Bug Fixes

### 📩 SMS Scan After Reinstall
- Scanning SMS after reinstalling no longer offers transactions that were already imported. The app now fully syncs from the server (including accounts) before scanning, with a "Syncing your saved transactions…" step.
- The same SMS captured live and later found by the inbox scan is now recognised as one transaction (previously saved twice).
- Transactions you deleted are no longer offered again by the scan.
- Re-imports no longer create sync conflicts.
- Long (multi-part) SMS are captured as one message.
- SMS transactions are matched to the right card or account by the last 4 digits first.
- Scanning needs only SMS permission; notification permission is optional.
- Read errors are shown instead of "No Transactions Detected", and the import message counts only new transactions.

### 🔄 Sync & Data
- Sync now fetches all pages of history, not only the first 200 records.
- Account balance changes are synced to the server.
- Android backup of app data is disabled, so a reinstall starts clean and restores from the server.
- Signing out uploads pending changes, warns if some could not be sent, then clears local data.
- Default budgets are no longer seeded on first launch (they were never shown and caused conflicts after reinstall).
- Auth tokens are no longer written to logs.

---

# Fiscora Release Notes - v1.0.3+4

## 🚀 Features & Enhancements

### 🌐 Server Migration
- Migrated sync server endpoint to `https://fiscora-api.duckdns.org`.
- Cleaned up REST sync entity mappings.

### 🔒 Auth & Profile
- **Sign Out Confirmation Dialog**: Tapping **Sign Out** on the Profile screen now displays a confirmation dialog with **Cancel** and **Sign Out** actions to prevent accidental logouts.
- **Session Guarding**: Optimized post-authentication setup to run strictly once per session.

### ⚡ Navigation & Visual Performance
- **Seamless Back Navigation (`PopScope`)**: Tapping back on sub-tabs smoothly returns to the Home tab. Tapping back on Home minimizes the app using `SystemNavigator.pop()`, eliminating root scaffold destruction and screen blinking.
- **Zero-Flicker Screen Transitions**: Updated Riverpod providers to use cached local values (`valueOrNull`) on Home, Accounts Carousel, and Budget screens, eliminating visual spinners, flashes, and layout jumps during navigation.
- **Smart Connectivity Throttling**: Updated `SyncEngine` connectivity listener to trigger sync cycles strictly on offline-to-online transitions.

### 📊 Budget Management
- **Category Budget Deletion**: Added budget deletion support inline on category budget cards and inside the category manager sheet.
- **"Set My First Budget" Action**: Fixed empty budget state action to directly open category selection bottom sheet.
