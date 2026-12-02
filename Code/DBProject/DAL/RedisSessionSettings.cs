using System;

namespace DBProject.DAL
{
	//Supplies the Azure Cache for Redis connection string of the session state provider (see sessionState in Web.config)
	public static class RedisSessionSettings
	{
		public static string GetConnectionString()
		{
			string connectionString = Environment.GetEnvironmentVariable("REDIS_CONNECTION_STRING");
			if (string.IsNullOrEmpty(connectionString))
			{
				throw new InvalidOperationException("REDIS_CONNECTION_STRING is not set.");
			}
			return connectionString;
		}
	}
}
