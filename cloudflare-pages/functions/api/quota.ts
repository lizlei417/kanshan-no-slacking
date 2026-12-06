import { handle, type Env } from "../_search";

export const onRequest: PagesFunction<Env> = context => handle(context, false);
