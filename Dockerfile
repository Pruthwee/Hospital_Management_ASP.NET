# escape=`
# HospitalManagementWithBlocker - ASP.NET Web Forms (.NET Framework 4.5.2) on IIS, Windows Server 2022 (LTSC 2022)

# ---- Build stage: restore, build and publish the Web Forms site (never shipped) ----
FROM mcr.microsoft.com/dotnet/framework/sdk:4.8-windowsservercore-ltsc2022 AS build
SHELL ["powershell", "-Command", "$ErrorActionPreference = 'Stop'; $ProgressPreference = 'SilentlyContinue';"]
WORKDIR C:/src/Code

# Project files first, so the restore layer is cached
COPY ["Code/Clinic Management System.sln", "./"]
COPY ["Code/DBProject/Clinic Management System.csproj", "Code/DBProject/packages.config", "DBProject/"]
# The reference assemblies of .NET Framework 4.5.2 are fetched too, in case the SDK image has no 4.5.2 targeting pack
RUN nuget restore "Clinic Management System.sln"; `
    if ($LASTEXITCODE -ne 0) { exit 1 }; `
    nuget install Microsoft.NETFramework.ReferenceAssemblies.net452 -Version 1.0.3 -OutputDirectory C:/refs; `
    if ($LASTEXITCODE -ne 0) { exit 1 }

# Source, then one publish to a folder; the Redis session state provider is loaded by name from Web.config,
# so it and its client are copied into bin, and the PDB files are removed
COPY Code/ ./
RUN msbuild "DBProject/Clinic Management System.csproj" /p:Configuration=Release /p:DeployOnBuild=true /p:WebPublishMethod=FileSystem /p:PublishUrl=C:/publish /p:DeleteExistingFiles=true /p:FrameworkPathOverride=C:/refs/Microsoft.NETFramework.ReferenceAssemblies.net452.1.0.3/build/.NETFramework/v4.5.2; `
    if ($LASTEXITCODE -ne 0) { exit 1 }; `
    foreach ($id in 'Microsoft.Web.RedisSessionStateProvider', 'StackExchange.Redis.StrongName') { `
      $pkg = Get-ChildItem -Path C:/src/Code/packages -Directory | Where-Object { $_.Name -match ('^' + [regex]::Escape($id) + '\.[0-9]') } | Select-Object -First 1; `
      $lib = Get-ChildItem -Path (Join-Path $pkg.FullName 'lib') -Directory | Where-Object { $_.Name -match '^net4' } | Sort-Object Name -Descending | Select-Object -First 1; `
      Copy-Item -Path (Join-Path $lib.FullName '*.dll') -Destination C:/publish/bin -Force `
    }; `
    Get-ChildItem -Path C:/publish -Recurse -Include *.pdb | Remove-Item -Force

# ---- Runtime stage: IIS with the published site ----
FROM mcr.microsoft.com/dotnet/framework/aspnet:4.5.2 AS runtime
SHELL ["powershell", "-Command", "$ErrorActionPreference = 'Stop'; $ProgressPreference = 'SilentlyContinue';"]
ENV ASPNETCORE_ENVIRONMENT=Production
WORKDIR C:/inetpub/wwwroot
COPY --from=build C:/publish/ ./
EXPOSE 80
# The base image's entry point (ServiceMonitor) keeps IIS (w3svc) running and passes the container's
# environment variables to the application pool; the platform probes GET /health.
