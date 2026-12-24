# Project Updates

Place a complete or partial Flutter project ZIP in this directory.

When a ZIP is pushed to `main`, GitHub Actions will:

1. Safely extract the archive.
2. Apply its files to the project.
3. Commit the applied changes.
4. Analyze and build Android and Windows releases.
5. Publish a new GitHub Release.

The ZIP may contain a top-level project folder (for example,
`WaslLink_Pro_v2/`) or project files directly.

To delete obsolete files or directories, place `update_manifest.json` in the
archive root with this format:

```json
{
  "delete": [
    "lib/old_feature.dart",
    "assets/unused"
  ]
}
```

Protected GitHub, generated build, dependency cache, and existing update
directories are never copied by the automation.
