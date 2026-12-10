# Onboarding

**Status:** current as of December 10, 2026. Code: `App/OnboardingFlowViews.swift`, `App/AccountStore.swift`, `App/KeaAurora.swift`.
**Funnel design and targets:** [LAUNCH-FTUE-AND-FUNNEL.md](../LAUNCH-FTUE-AND-FUNNEL.md) · **Logic:** [accounts design](../design/accounts-analytics-growth.md#onboarding-funnel)

## Goal

Show a real, useful Kea call before asking for anything. The account comes after the user has seen value ("first win"). The flow is always dark, over the animated aurora.

## Step order (default, "value first")

`welcome → goals → make_it_yours → first_win → email → code → first_name → notifications`

An invite link replaces `welcome` and `goals` with `referral_welcome`.

## Shared chrome

- **Intro:** the 112 pt bird sits centred while the aurora brightens from 0 to 1 over 1.1 s. After 0.2 s the bird glides into its welcome position (matched geometry, spring 0.6/0.84).
- **Step transitions:** forward steps rise in from 28 pt below with a blur. Back steps fall (spring 0.62/0.88). The aurora shifts mood per step (welcome, question, picks, win, account, alerts) over 1.6 s.
- **Top bar** (all steps after welcome):
  - a 40 pt glass back chevron;
  - a 5 pt progress capsule with a cyan → white gradient and glow, labelled for VoiceOver as "Progress, N percent";
  - **Skip** on question steps only.
- **Content** enters in a stagger (0.08 s + 0.06 s per element). Under Reduce Motion everything appears at once and the aurora is still.

## Screens

### Welcome
- 64 pt bird with a slow 4.2 s float.
- "KEA" in tracked cyan; the headline **"Your own analyst."** (display 54 Light); one line of body text.
- A **live call card** (glass, radius 24) showing a real current call from `kea_calls`. While it loads, a placeholder pulses every 0.9 s.
- The line "Read-only. Kea never trades for you."
- **See today's calls** (primary, ice fill with a cyan glow) goes to the next step.
- **Have an invite code?** reveals a glass mono field and a **Use** button, enabled at 4 or more characters. A valid code switches to the referral flow; an invalid one shows an inline error.
- **I have an account** jumps to the email step.

### Goals (choice steps)
- Glass rows, each with a select mark: a circle for single choice, a rounded square for multiple choice. The fill springs in and a check draws.
- Every pick fires a selection haptic.
- Single-choice steps advance automatically 260 ms after a pick.
- **Continue** stays at 45% opacity and disabled until something is picked.

### Make it yours
- For referrals, an optional "Start with {name}'s watchlist" card.
- Up to 14 ticker chips, companies Kea covers first, each showing its rating word.
- Tapping a chip selects it: ice fill, scale 1.04, haptic.
- The button reads **"See Kea's calls on these N"**.

### First win
- A greeting.
- Call cards for the picked companies, plus one call "from the other side of the desk" so the user sees a contrasting view.
- The button reads **Save my watchlist** (continue to account) or **Meet Kea**.
- Logs `first_win_viewed`.

### Email
- **Sign in with Apple** (white, 54 pt, radius 14), shown only when enabled in config.
- An "or" divider, then an email field (title3; the glass lights up on focus).
- The terms line.
- **Email me a code** (shows a spinner while busy). Errors appear inline under the field.

### Code
- Six glass digit boxes, 62 pt tall, driven by one hidden one-time-code field, so autofill from Mail works. Each digit pops in with a spring; the active box is lit.
- At six digits it verifies automatically and shows "Checking…". A wrong code clears the boxes and shows an inline message.
- **Use a different email** goes back a step.
- **Resend in Ns** has a 30 s cooldown.
- VoiceOver label: "Six-digit code".
- Opening the emailed magic link instead also signs in.

### First name
- One field, glass lit on focus. Used for greetings only.

### Notifications
- An example notification card, labelled **EXAMPLE**.
- **Turn on notifications** shows the system prompt; **Not now** skips it. Either way onboarding completes and the app opens on the Kea tab.

## Events

`onboarding_started`, `onboarding_step_viewed`, `onboarding_step_completed`, `onboarding_step_skipped`, `signup_method_selected`, `signup_code_sent`, `signup_completed`, `signup_error`, `first_win_viewed`, `notifications_prompt_answered`, `onboarding_completed`, `referral_opened`. Each screen is also tracked as `onboarding_<step>`.

## Acceptance checks

- A brand-new install reaches a real call on the first screen with no account.
- Killing the app mid-funnel resumes at the same step.
- With Reduce Motion on, nothing moves except opacity.
- At the largest accessibility text size, no button is clipped and every step scrolls.
