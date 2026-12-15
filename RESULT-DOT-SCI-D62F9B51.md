# RESULT dot-sci d62f9b51 frozen dual-arm verification

- Head: d62f9b51f39ee2f5c65dffbf47cf1be38b7c9006 (verifier: require the typed scalar before certifying branch successors)
- Parent arm: d88c91e4c56212b9e50f7bde341cb2c9bf77a215 (verifier: verify the certified read leaf's actual scalar result)
- Venue: 25027 host 0bjhddea-RWzdJRUy7S via FRP VPS3 46.8.78.81; workdir /media/vdb/xiaomao/verify-dot-sci-d62f9b51/
- Window: 2026-12-15 19:09:49-20:10:34 CST (verify-markers.log)
- Builds: both arms built frozen; zig-out/bin/sa sha256 head 219a3e626967b259ac0d491326eb13ed54983da50fe84d3a289aa2aa675b4ee3, parent 8c63e7440aa62baf8683654bd62a00e9ba80a228192dc085aa1394b4e051dc86

## Probes (no differential)

Probe matrices r1 (21 cells), r2 (15), r3 (12) and regress all rc=0 on both arms; logs byte-identical between arms:

- probes 7a2b3ad22806d1c247c3f14b8d3ebfecef52cc52f1b8b19ba9893a2b5e6b6d28
- probes-r2 ae7b0f9655149d0b11039639cae85b9601e18f36128ac9fb632aa1dea615f2c9
- probes-r3 33d50c93a4607a4ed87fd1a8c5c792ec939387f8a8ce24e8acb7c548a4aeecbf
- regress 123b573f456be2c1152edc43f6e5addce2b3025df145a789fa734365783ffdc2

Legal forms pass check on both arms; strict rejections carry identical codes (explicit_terminator / split_loan / branch_contract). These matrices do not separate the arms: no property differential is demonstrated, and none is claimed.

## zig test (partial, both arms)

Both arms hit the 1800s timeout (test_rc=124): head 19:10:34-19:40:34, parent 19:40:34-20:10:34. Each arm hung on a final test binary (parent log static from 19:49:52, 76303B at kill). Failure-name sets extracted from `error: '<name>' failed:` / `terminated with signal` lines:

- head 28, parent 29, common 28, head-only 0, parent-only 1
- parent-only: sa_ssh_test.test.ssh server vs system ssh client: pubkey auth + exec (passed in head arm; 363-suite counts head 351 pass/12 fail vs parent 350 pass/12 fail/1 crash) - pre-existing/flaky direction, not a head regression
- form difference on a common failure: sa_pty echo output test failed in head, ABRT crash in parent; same spawnArgv site sa_pty.zig:300, non-pass on both arms
- fail lists sha256: head f8a7cd20b3b133356b0d23aef8e1d8648649aa5448ecde5a82f6b4b4ace2935a, parent 014b7adae2d17932f4ba76c008d18894593715e2bd0edca0288c21a6fe1bf74a

Caliber limit: the test comparison covers suites completed before each arm's timeout; tail suites were unrun in both arms. This verdict rests on the completed-suite differential plus probe identity, not on a full green run.

## Verdict

PASS on the frozen differential caliber: zero head-only failures, probe matrices identical. Property-specific separation is not demonstrated by these probes.

Evidence: 25027:/media/vdb/xiaomao/verify-dot-sci-d62f9b51/logs/{verify-markers.log,test-arm-head.log,test-arm-parent.log,probes-head.log,probes-r2-head.log,probes-r3-head.log,regress-head.log,fails-head-full.txt,fails-parent-full.txt}
