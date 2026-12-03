# Security

Galah has access to your microphone, your keystrokes (to detect the hotkey) and Accessibility (to paste).
Please take security reports seriously, and report them privately.

**To report a vulnerability**, use GitHub's [private vulnerability reporting](../../security/advisories/new)
rather than a public issue. Please include steps to reproduce. You should hear back within a week.

What's in scope:

- Anything that sends audio, transcripts or history off the device
- Paths that let a downloaded model write outside its folder
- The web view bridge (`pf://` scheme and the `pf` message handler)
- Keystrokes captured or changed beyond the configured hotkey and Space
