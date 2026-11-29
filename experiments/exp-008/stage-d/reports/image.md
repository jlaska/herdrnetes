# Image + version-compatibility report (P1 + D-5), agent-generated

Full record: ../VERSIONS.md. Files: image/{Containerfile,entrypoint.sh,config.toml,ssh_config,build.sh,bashrc,pane-shell}, tests/image/run.sh, proposed-workflow-exp008d-herdr-image.yml.

- Digests (local OCI, hn-attach sha256 7058636f…369bcb): H_A (0.9.4) manifest sha256:ec6cbba5…a2f7d; H_B (0.9.5) sha256:7f298c90…6af78; H_B2 sha256:62f337e8…6bf09.
- Herdr 0.9.4 `493304fb…675b23`, 0.9.5 `14d9e8bc…59929d`, openshell `2db8e54f…7e69` (tarball `3856ac7b…bd2d`): all hashed inside the images.
- Reproducibility: each variant built twice with --no-cache; digests and image ids identical.
- H_B vs H_B2: identical layers and config; only the digest-control label differs.
- FIND-079 attestation not repeated (needs a GitHub credential); checksums only.
- Tests: tests/image/run.sh 71 PASS / 0 FAIL / 1 SKIP; with REBUILD_CHECK=1 PASS 74 / FAIL 0 / SKIP 0.
- Compatibility: persist/cli/config/server code unchanged between 0.9.4 and 0.9.5; SNAPSHOT_VERSION 3 in both. See VERSIONS.md section 4-5.
