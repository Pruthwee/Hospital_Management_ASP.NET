using System.Web;

namespace DBProject
{
	//health-check-endpoint: GET /health answers a JSON status for the Kubernetes liveness and readiness probes
	public class HealthCheckHandler : IHttpHandler
	{
		public bool IsReusable
		{
			get { return true; }
		}

		public void ProcessRequest(HttpContext context)
		{
			context.Response.StatusCode = 200;
			context.Response.ContentType = "application/json";
			context.Response.Cache.SetCacheability(HttpCacheability.NoCache);
			context.Response.Write("{\"status\":\"Healthy\"}");
		}
	}
}
