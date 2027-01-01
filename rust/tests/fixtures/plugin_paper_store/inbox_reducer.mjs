// Written by tool/refresh_plugin_paper_store.mjs. Do not edit.
export class ApiError extends Error {
  constructor(status, code, extra = {}) {
    super(`${code} ${JSON.stringify(extra)}`);
    this.status = status;
    this.code = code;
  }
}
