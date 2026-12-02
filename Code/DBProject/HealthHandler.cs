using System.Web;

namespace DBProject
{
	//Health check endpoint: GET /health answers a JSON status as long as the web application runs
	public class HealthHandler : IHttpHandler
	{
		public bool IsReusable
		{
			get { return true; }
		}

		public void ProcessRequest(HttpContext context)
		{
			context.Response.ContentType = "application/json";
			context.Response.StatusCode = 200;
			context.Response.Cache.SetCacheability(HttpCacheability.NoCache);
			context.Response.Write("{\"status\":\"Healthy\"}");
		}
	}
}
