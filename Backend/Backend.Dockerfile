FROM mcr.microsoft.com/dotnet/sdk:8.0 AS app-builder

WORKDIR /app

COPY ["ECommerce-API.sln" ,"./"]
COPY ["ECommerce-API/ECommerce-API.csproj" ,"ECommerce-API/ECommerce-API.csproj"]
COPY ["E-Commerce.DAL/E-Commerce.DAL.csproj" ,"E-Commerce.DAL/E-Commerce.DAL.csproj"]
COPY ["E-Commerce.BLL/E-Commerce.BLL.csproj" ,"E-Commerce.BLL/E-Commerce.BLL.csproj"]

RUN dotnet restore "ECommerce-API.sln"

COPY . .

WORKDIR /app/ECommerce-API/

RUN dotnet publish "ECommerce-API.csproj" -c Release -o /app/publish --no-restore

FROM mcr.microsoft.com/dotnet/aspnet:8.0

RUN apt-get update && apt-get install -y --no-install-recommends curl && rm -rf /var/lib/apt/lists/*

WORKDIR /app

COPY --from=app-builder /app/publish/ ./

EXPOSE 8080

ENTRYPOINT  [ "dotnet", "ECommerce-API.dll" ]