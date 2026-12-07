import { Worker } from "bullmq";
const raw = process.env.REDIS_URL;
if (!raw) throw new Error("REDIS_URL required");
const url = new URL(raw);
if (!["redis:","rediss:"].includes(url.protocol)) throw new Error("Invalid Redis protocol");
const worker = new Worker("vinclea-smoke", async job => {
  if (job.name !== "health") throw new Error("Unsupported job");
  return {status:"ok"};
}, {connection:{host:url.hostname,port:Number(url.port || 6379),username:url.username || undefined,password:url.password ? decodeURIComponent(url.password):undefined,db:Number(url.pathname.slice(1)||0),tls:url.protocol==="rediss:"?{}:undefined,maxRetriesPerRequest:null}});
worker.on("error", error => console.error("Worker error",error.message));
for (const signal of ["SIGINT","SIGTERM"] as const) process.once(signal,()=>{void worker.close().catch(()=>{process.exitCode=1;});});

