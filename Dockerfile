# escape=`
# HospitalManagWithBlocker: ASP.NET Web Forms (.NET Framework 4.5.2) on IIS, Windows container.
# Build stage: .NET Framework SDK on Windows Server 2022 (LTSC 2022). Runtime stage: the job's base image.
# The host (AKS Windows node pool) OS version must match the Windows Server version of the runtime image.
FROM mcr.microsoft.com/dotnet/framework/sdk:4.8-windowsservercore-ltsc2022 AS build
SHELL ["powershell", "-Command", "$ErrorActionPreference = 'Stop'; $ProgressPreference = 'SilentlyContinue';"]
WORKDIR C:\src

# Project files first, so the NuGet restore layer is cached
COPY ["Code/Clinic Management System.sln", "Code/"]
COPY ["Code/DBProject/Clinic Management System.csproj", "Code/DBProject/"]
COPY ["Code/DBProject/packages.config", "Code/DBProject/"]
# The project targets .NET Framework 4.5.2: its reference assemblies are installed for the build
RUN nuget restore 'Code/Clinic Management System.sln'; nuget install Microsoft.NETFramework.ReferenceAssemblies.net452 -Version 1.0.3 -OutputDirectory C:/refasm

# Source, then one web publish into C:\publish
COPY Code/ Code/
RUN msbuild 'Code\DBProject\Clinic Management System.csproj' /p:Configuration=Release /p:DeployOnBuild=true /p:WebPublishMethod=FileSystem /p:DeleteExistingFiles=true /p:publishUrl=C:\publish /p:FrameworkPathOverride=C:\refasm\Microsoft.NETFramework.ReferenceAssemblies.net452.1.0.3\build\.NETFramework\v4.5.2 /m /nologo

FROM mcr.microsoft.com/dotnet/framework/aspnet:4.5.2
SHELL ["powershell", "-Command", "$ErrorActionPreference = 'Stop'; $ProgressPreference = 'SilentlyContinue';"]

# Time zone and culture of the application
RUN tzutil /s 'UTC'
ENV TZ=UTC `
    ASPNET_ENVIRONMENT=Production

WORKDIR C:\inetpub\wwwroot
RUN Remove-Item -Recurse -Force 'C:/inetpub/wwwroot/*' -ErrorAction SilentlyContinue
COPY --from=build C:/publish/ ./

# Smaller image: no symbols or sources in the final layer
RUN Get-ChildItem -Path 'C:/inetpub/wwwroot' -Recurse -Include '*.pdb','*.cs' | Remove-Item -Force

# REDIS_CONNECTION_STRING (session state) and ConnectionStrings__sqlCon1 (database) are set at run time, never in the image.
# IIS is started by the base image's ServiceMonitor entry point, which also handles the stop signal and passes the container's environment to the application pool.
EXPOSE 80
