ALTER TABLE "submission" ADD COLUMN "isPartial" boolean NOT NULL DEFAULT false;
ALTER TABLE "checklist_item" ADD COLUMN "allowsPartial" boolean NOT NULL DEFAULT false;
