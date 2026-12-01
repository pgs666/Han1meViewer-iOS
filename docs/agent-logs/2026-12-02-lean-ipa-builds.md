# Keep IPA builds focused on packaging

## User Input

Original: 构建流程不要保留一堆浪费时间的检查，修改掉

English: Remove unnecessary, time-consuming checks from the build pipeline.

## Changes and verification

Removed the runner inventory report from Debug CI and the JVM test and iPad bundle-check invocations from both IPA workflows. The tests and standalone bundle checker remain available on demand. Build tools, dependency caches, native compilation, packaging, and publication are unchanged. Validated both YAML job definitions and the remaining shell steps locally; did not create a release for verification.
