// Lambda's entry points: index.collect, index.detect, index.webhook, index.search.
import * as app from "./app.mjs";
import { deps } from "./aws.mjs";

export const collect = () => app.collect(deps);
export const detect = (event) => app.detect(deps, event);
export const webhook = (event) => app.webhook(deps, event);
export const search = (event) => app.search(deps, event);
