# escape=`
# HospitalManagWithBlockeGcp: ASP.NET Web Forms on .NET Framework 4.5.2, served by IIS in a Windows container.
# The Windows host (the GKE Windows node) must run a Windows Server version that matches these images.

# ---- Build stage: restores the NuGet packages and publishes the web application to C:\publish
FROM mcr.microsoft.com/dotnet/framework/sdk:4.8-windowsservercore-ltsc2022 AS build
SHELL ["powershell", "-Command", "$ErrorActionPreference = 'Stop'; $ProgressPreference = 'SilentlyContinue';"]
WORKDIR C:\src

# Project files first, so the package restore layer is cached until a package changes
COPY ["Code/Clinic Management System.sln", "Code/"]
COPY ["Code/DBProject/Clinic Management System.csproj", "Code/DBProject/"]
COPY ["Code/DBProject/packages.config", "Code/DBProject/"]
RUN nuget restore 'Code\Clinic Management System.sln'

# Then the source, and one publish to a folder
COPY Code/ Code/
RUN msbuild 'Code\DBProject\Clinic Management System.csproj' /p:Configuration=Release /p:DeployOnBuild=true /p:WebPublishMethod=FileSystem /p:PublishUrl=C:\publish /p:DeleteExistingFiles=true /p:Platform=AnyCPU

# ---- Runtime stage: IIS with the published site only
FROM mcr.microsoft.com/dotnet/framework/aspnet:4.5.2 AS runtime
SHELL ["powershell", "-Command", "$ErrorActionPreference = 'Stop'; $ProgressPreference = 'SilentlyContinue';"]
WORKDIR C:\inetpub\wwwroot
COPY --from=build C:/publish/ ./

# Debug symbols are not needed to run the site
RUN Get-ChildItem -Path C:\inetpub\wwwroot -Recurse -Include *.pdb | Remove-Item -Force

ENV ASPNETCORE_ENVIRONMENT=Production
# The settings the application reads from the environment: ConnectionStrings__sqlCon1 and REDIS_CONNECTION_STRING
# are given when the container runs (Kubernetes Secret or docker-compose), never written into the image.

EXPOSE 80
# The base image's entry point (ServiceMonitor, w3svc) keeps IIS running and stops it cleanly on a shutdown signal.
