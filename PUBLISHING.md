# Publishing the .NET SDK

Commit and merge release changes before creating the final NuGet package. Build from a clean checkout of the intended release commit so the package's repository metadata identifies the source that was compiled.

From the repository root, with the .NET 8 SDK or later:

```powershell
git status --short
dotnet run --project tests/Smspva.Tests.csproj -c Release
dotnet pack src/Smspva/Smspva.csproj -c Release
./scripts/package-smoke.ps1
```

The smoke check rejects dirty checkouts, mismatched package versions and repository commit metadata that differs from `HEAD`. It also installs the package into a separate consumer. If the release commit changes after packing, rebuild and rerun the check before uploading.

Upload the checked `.nupkg` from `artifacts/` to the existing `Smspva.Sdk` package on NuGet.org. Never replace or reuse an accepted version. After validation and indexing finish, restore the exact version from NuGet.org into a separate project with a clean package cache and verify it before announcing the release.
