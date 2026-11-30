import { ShowToastEvent } from "lightning/platformShowToastEvent";

/**
 * Turns any Apex, LDS or JS error into a readable message.
 * Handles AuraHandledException bodies, DML/field errors from LDS and plain JS errors.
 */
export function reduceErrors(error) {
  const errors = Array.isArray(error) ? error : [error];
  return errors
    .filter((e) => !!e)
    .flatMap((e) => {
      const body = e.body;
      if (Array.isArray(body)) {
        return body.map((b) => b.message);
      }
      if (body?.output) {
        const pageErrors = (body.output.errors || []).map((x) => x.message);
        const fieldErrors = Object.values(body.output.fieldErrors || {})
          .flat()
          .map((x) => x.message);
        const all = [...pageErrors, ...fieldErrors];
        if (all.length) {
          return all;
        }
      }
      if (body?.message) {
        return [body.message];
      }
      return [e.message || String(e)];
    })
    .filter((m) => !!m)
    .join(", ");
}

export function toast(component, title, message, variant = "success") {
  component.dispatchEvent(new ShowToastEvent({ title, message, variant }));
}

export function toastError(component, error, title = "Something went wrong") {
  toast(component, title, reduceErrors(error), "error");
}

export function recordUrl(objectApiName, recordId) {
  return recordId ? `/lightning/r/${objectApiName}/${recordId}/view` : null;
}
