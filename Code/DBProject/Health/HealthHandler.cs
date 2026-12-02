using System.Web;

namespace DBProject.Health
{
    // GET /health: answers a JSON status while the web application is running.
    // It does not use the session (no IRequiresSessionState) and touches no database or Redis.
    public class HealthHandler : IHttpHandler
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
