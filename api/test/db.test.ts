import { describe, expect, it } from "vitest";
import { connectionOptions } from "../src/db.js";

describe("connectionOptions", () => {
  it("reads sslmode like libpq", () => {
    const url = "postgresql://postgres.ref:p%40ss@aws-0-us-east-1.pooler.supabase.com:5432/postgres";
    expect(connectionOptions(`${url}?sslmode=require`)).toEqual({ connectionString: url, ssl: { rejectUnauthorized: false } });
    expect(connectionOptions(`${url}?sslmode=verify-full`)).toEqual({ connectionString: url, ssl: true });
    expect(connectionOptions(url)).toEqual({ connectionString: url });
  });

  it("always checks the certificate once its issuer is known", () => {
    const url = "postgresql://u:p@db.example.com:5432/postgres";
    expect(connectionOptions(`${url}?sslmode=require`, "PEM")).toEqual({ connectionString: url, ssl: { ca: "PEM", rejectUnauthorized: true } });
  });
});
