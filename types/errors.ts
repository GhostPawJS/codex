/** Domain errors thrown by every operation. */

type CodexErrorCode = 'conflict' | 'invariant' | 'not_found' | 'state' | 'validation';

declare class CodexError extends Error {
	readonly code: CodexErrorCode;
	constructor(code: CodexErrorCode, message: string);
}

declare class CodexConflictError extends CodexError {
	constructor(message: string);
}

declare class CodexInvariantError extends CodexError {
	constructor(message: string);
}

declare class CodexNotFoundError extends CodexError {
	constructor(message: string);
}

declare class CodexStateError extends CodexError {
	constructor(message: string);
}

declare class CodexValidationError extends CodexError {
	constructor(message: string);
}

declare function isCodexError(value: unknown): value is CodexError;

export {
	CodexConflictError,
	CodexError,
	CodexInvariantError,
	CodexNotFoundError,
	CodexStateError,
	CodexValidationError,
	isCodexError,
};
export type { CodexErrorCode };
