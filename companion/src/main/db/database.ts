/**
 * The local database: SQLite through Node's built-in driver (node:sqlite), so the app has no
 * native module to compile. One file in the user data folder; works offline.
 */
import { DatabaseSync } from "node:sqlite";
import { registerScope } from "../scope";

export type Database = DatabaseSync;

export function openDatabase(path: string): Database {
  const db = new DatabaseSync(path);
  db.exec("PRAGMA foreign_keys = ON;");
  if (path !== ":memory:") {
    db.exec("PRAGMA journal_mode = WAL;");
  }
  registerScope(db);
  return db;
}

/** Runs fn inside one transaction: all of it, or nothing. */
export function transaction<T>(db: Database, fn: () => T): T {
  db.exec("BEGIN");
  try {
    const result = fn();
    db.exec("COMMIT");
    return result;
  } catch (error) {
    db.exec("ROLLBACK");
    throw error;
  }
}
