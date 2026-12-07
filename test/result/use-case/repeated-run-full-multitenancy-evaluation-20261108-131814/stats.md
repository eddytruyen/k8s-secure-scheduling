| Run | Repeats | Pass rate | throughput_p50 | throughput_p90 | throughput_p99 | e2e_p50_ms | e2e_p90_ms | e2e_p99_ms | admission_p50_ms | admission_p90_ms | admission_p99_ms | validation_p99_ms | classify_p50_ms | classify_p90_ms | classify_p99_ms | gate_p50_ms | gate_p90_ms | gate_p99_ms | sched_phase_p50_ms | sched_phase_p90_ms | sched_phase_p99_ms | classification_source[admission] | classification_source[appclass_operator] |
|---|---|---|---|---|---|---|---|---|---|---|---|---|---|---|---|---|---|---|---|---|---|---|---|
| klastos-n1000/measurements/uc1 | 5 | 5/5 | 40.0 ± 0.0 | 47.4 ± 0.09 | 47.4 ± 0.09 | 9.6 ± 0.13 | 17.9 ± 0.8 | 2210.1 ± 292.9 | - | - | - | - | 0.0 ± 0.0 | 0.0 ± 0.0 | 2100.6 ± 201.44 | 260.1 ± 27.93 | 912.9 ± 375.8 | 1437.8 ± 389.86 | 9.3 ± 0.12 | 14.7 ± 0.36 | 22.8 ± 1.46 | 932.4 ± 3.65 | 67.6 ± 3.65 |
| klastos-n1000/measurements/uc2 | 5 | 5/5 | 40.0 ± 0.0 | 47.4 ± 0.22 | 47.4 ± 0.22 | 9.8 ± 0.23 | 18.3 ± 0.53 | 1778.6 ± 133.94 | - | - | - | - | 0.0 ± 0.0 | 0.0 ± 0.0 | 1646.9 ± 139.14 | 304.8 ± 124.29 | 844.5 ± 324.67 | 1197.1 ± 459.38 | 9.4 ± 0.26 | 15.0 ± 0.45 | 24.6 ± 2.63 | 935.2 ± 4.32 | 64.8 ± 4.32 |

<!-- admission:begin (written by update-latest-results.py) -->

## Admission (apiserver-side)

Not part of the e2e latency above: the watcher first sees a pod after admission. Source: `~/campaign-n1000-logs-20261108-124342/admission-2_12_multi-tenancy_classToTopology__klastos_arm_.txt` (apiserver metrics over all steps and repeats of this sweep). The POST pods mean is exact and covers all webhooks plus persistence; exact mean request-to-scheduled = that mean + the mean e2e above (means add, percentiles do not). Webhook percentiles are histogram bucket upper bounds.

```
webhook                                        type        op      rej      calls     mean   p50<=   p90<=   p99<=
csi-admission.scheduling.diktyo.x-k8s.io       admit       CREATE  false    10000    7.2ms     5ms    25ms   100ms

POST pods request, apiserver-side (webhooks + persistence): calls=10031 mean=12.3ms
Exact mean from request to scheduled = this mean + the watcher's mean e2e (means add; percentiles do not).
```

<!-- admission:end -->
