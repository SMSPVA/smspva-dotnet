$ErrorActionPreference = 'Stop'
$sdkRoot = [IO.Path]::GetFullPath((Join-Path $PSScriptRoot '..'))
if (git -C $sdkRoot status --porcelain) { throw 'Release checks require a clean working tree' }
$expectedCommit = (git -C $sdkRoot rev-parse HEAD).Trim()
if ($LASTEXITCODE -ne 0) { throw 'Could not determine the release commit' }
[xml]$project = Get-Content -LiteralPath (Join-Path $sdkRoot 'src/Smspva/Smspva.csproj') -Raw
$version = [string]$project.Project.PropertyGroup.Version
$archive = [IO.Compression.ZipFile]::OpenRead((Join-Path $sdkRoot "artifacts/Smspva.Sdk.$version.nupkg"))
try {
    $entry = $archive.Entries | Where-Object { $_.FullName.EndsWith('.nuspec') } | Select-Object -First 1
    if (!$entry) { throw 'Package metadata is missing' }
    $reader = [IO.StreamReader]::new($entry.Open())
    try { [xml]$metadata = $reader.ReadToEnd() } finally { $reader.Dispose() }
    if ([string]$metadata.package.metadata.version -ne $version) { throw 'Packaged version differs from the project' }
    if ([string]$metadata.package.metadata.repository.commit -ne $expectedCommit) { throw 'Packaged source commit differs from HEAD; repack from the clean release commit' }
} finally { $archive.Dispose() }
$smokePath = Join-Path $sdkRoot '.checks/consumer'
New-Item -ItemType Directory -Force -Path $smokePath | Out-Null
@"
<Project Sdk="Microsoft.NET.Sdk">
  <PropertyGroup><OutputType>Exe</OutputType><TargetFramework>net8.0</TargetFramework><Nullable>enable</Nullable><ImplicitUsings>enable</ImplicitUsings><TreatWarningsAsErrors>true</TreatWarningsAsErrors></PropertyGroup>
  <ItemGroup><PackageReference Include="Smspva.Sdk" Version="[$version]" /></ItemGroup>
</Project>
"@ | Set-Content -LiteralPath (Join-Path $smokePath 'Consumer.csproj')
@'
<configuration><packageSources><clear/><add key="local" value="../../artifacts" /></packageSources></configuration>
'@ | Set-Content -LiteralPath (Join-Path $smokePath 'NuGet.Config')
@'
using System.Net;
using Smspva;
using var handler = new LocalHandler();
using var http = new HttpClient(handler);
using (var sdk = new SmspvaClient(httpClient:http)) {
    var result = await sdk.Email.GetDataAsync(new EmailGetDataRequest { Pcode = "example" });
    if (result.GetProperty("status").GetInt32() != 1) throw new Exception("Package call failed");
    try { await sdk.Activation.GetBalanceAsync(); throw new Exception("Missing key accepted"); }
    catch (ValidationException) { }
}
using (var second = new SmspvaClient(httpClient:http)) await second.Email.GetProvidersAsync();
using (var authenticated = new SmspvaClient("local-key",httpClient:http)) {
    var counts = await authenticated.Activation.GetAllNumberCountsCompactAsync();
    if (counts.GetProperty("data")[0].GetProperty("Services").GetProperty("opt20").GetInt32() != -2) throw new Exception("Raw count changed");
    var country = await authenticated.Activation.GetCountryNumberCountsCompactAsync(new ActivationGetCountryNumberCountsCompactRequest("ua"));
    if (country.GetProperty("data")[0].GetProperty("Rating").GetInt32() != 11) throw new Exception("Raw rating changed");
}
using var stream = typeof(SmspvaClient).Assembly.GetManifestResourceStream("Smspva.contracts.json")!;
using var document = System.Text.Json.JsonDocument.Parse(stream);
if (document.RootElement.GetProperty("operations").EnumerateObject().Count() != 62) throw new Exception("Missing bundled contracts");
Console.WriteLine("Installed NuGet package: typed records, live-method dispatch, bundled contracts and injected HttpClient ownership OK; no production request made.");
sealed class LocalHandler : HttpMessageHandler {
    protected override Task<HttpResponseMessage> SendAsync(HttpRequestMessage request, CancellationToken cancellationToken) {
        if (request.RequestUri!.Query.Contains("apikey")) throw new Exception("Public method leaked credentials");
        var body = request.RequestUri.AbsolutePath.StartsWith("/activation/")
            ? "{\"statusCode\":200,\"data\":[{\"Operator\":\"DonorExample\",\"Country\":\"UA\",\"Services\":{\"opt20\":-2},\"Rating\":11}]}"
            : "{\"status\":1,\"data\":[]}";
        return Task.FromResult(new HttpResponseMessage(HttpStatusCode.OK) { Content = new StringContent(body) });
    }
}
'@ | Set-Content -LiteralPath (Join-Path $smokePath 'Program.cs')
dotnet run --project (Join-Path $smokePath 'Consumer.csproj')
if ($LASTEXITCODE -ne 0) { throw 'Installed-package smoke failed' }
