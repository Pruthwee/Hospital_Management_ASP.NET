using System;

namespace DBProject.DAL
{
    // Supplies the Redis (Memorystore) connection string to the Redis session state provider
    // configured in Web.config. The value is read from the environment, never kept in the image.
    public static class RedisSessionSettings
    {
        public static string GetConnectionString()
        {
            string connectionString = Environment.GetEnvironmentVariable("REDIS_CONNECTION_STRING");
            if (string.IsNullOrWhiteSpace(connectionString))
            {
                throw new InvalidOperationException("REDIS_CONNECTION_STRING is not set.");
            }
            return connectionString + (connectionString.IndexOf("abortConnect", StringComparison.OrdinalIgnoreCase) >= 0 ? "" : ",abortConnect=false");
        }
    }
}
