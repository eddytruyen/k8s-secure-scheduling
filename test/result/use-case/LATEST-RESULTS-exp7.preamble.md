## Experiment 7 (RQ5): gated vs. spec-based AppClass scheduling delay

This file covers only the Experiment 7 campaign: `~/derivation/exp7/campaign-n1000-logs-20261216-100938` on .138
(`EXP7=true`, 2026-12-16 10:09 → 2026-12-17 08:43 UTC, campaign exit 0). It is a mode of the Experiment 1 campaign,
see `klastos/experiment7/README.md`. Only the KLASTOS arms ran, each twice on one deployed stack:

- **`<arm>-gated`** is Variant A: the normal run, where the harness deletes the AppClass after each run.
- **`<arm>-spec`** is Variant B: the AppClass kept (`KEEP_APPCLASS=true`, sticky status) from an unmeasured warm-up
  run, so the webhook knows each pod's class at admission.

Experiment 14 measures both variants inside every step (`MT14_MODES`: `cold` = A, `warm` = B) and is listed under
its plain arm.

Checkouts: klastos `appclass-derivation` 4853843, Nestor-paper `appclass_operator-derivation` c3a2d275,
k8s-secure-scheduling `main`. Images (`IMAGES.txt` in the campaign log dir):

| Component | Image | Image ID | Docker Hub digest | Source |
|---|---|---|---|---|
| UCSS | `decomads/ucsss:latest` | `c907eda61c9d` | `sha256:e62e628e…` | Nestor-paper c3a2d27; UCSS code identical to tag ucss/v1.13.0 (#167, CSI stamp) |
| csi-gate-webhook | `decomads/csi-gate-webhook:latest` | `0031deabdd51` | `sha256:5c2f12e8…` | Nestor-paper `feat/webhook-annotate-interclass` 0f2681db: also annotates a gated interclass pod whose class is known |
| AppClass operator | `decomads/appclasscontroller-derivation:latest` | `6d22411a10ed` | `sha256:467be5a2…` | Nestor-paper appclass_operator-derivation, `MergedAppClass_operator_v3_derivation.py`, stamp (#168), rejected sentinel (#163/#171) |
| Scheduler | `klastos-scheduler:stamp` | `f6829a426d39` | none, local only | nestor-scheduling-work PR #10 (stamp check), built 2026-12-15 02:11 UTC on .138 |
