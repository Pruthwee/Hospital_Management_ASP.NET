using System;

namespace DBProject
{
	//Supplies the Redis (Amazon ElastiCache) connection string of the distributed session state provider.
	//The value comes from the environment (a Kubernetes Secret on EKS), never from the code or Web.config.
	public static class RedisSessionSettings
	{
		public static string GetConnectionString()
		{
			string connection = Environment.GetEnvironmentVariable("REDIS_CONNECTION_STRING");
			if (string.IsNullOrEmpty(connection))
			{
				throw new InvalidOperationException("REDIS_CONNECTION_STRING is not set.");
			}
			return connection;
		}
	}
}
