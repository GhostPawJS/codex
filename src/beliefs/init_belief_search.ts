import type { CodexDb } from '../database.ts';

const addClaim = 'INSERT INTO beliefs_fts(rowid,claim) VALUES(new.id,new.claim);';
const deleteClaim =
	"INSERT INTO beliefs_fts(beliefs_fts,rowid,claim) VALUES('delete',old.id,old.claim);";
export function updateTrigger() {
	return `beliefs_au AFTER UPDATE OF claim ON beliefs BEGIN
			${deleteClaim}
			${addClaim}
		END`;
}

export function initBeliefSearch(db: CodexDb): void {
	db.exec(`
		CREATE VIRTUAL TABLE IF NOT EXISTS beliefs_fts USING fts5(
			claim,
			content='beliefs',
			content_rowid='id',
			tokenize='porter unicode61'
		);
		CREATE TRIGGER IF NOT EXISTS beliefs_ai AFTER INSERT ON beliefs BEGIN
			${addClaim}
		END;
		CREATE TRIGGER IF NOT EXISTS beliefs_ad AFTER DELETE ON beliefs BEGIN
			${deleteClaim}
		END;
		CREATE TRIGGER IF NOT EXISTS ${updateTrigger()};
		INSERT INTO beliefs_fts(beliefs_fts) VALUES('rebuild');
	`);
}
