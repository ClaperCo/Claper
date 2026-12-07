defmodule Claper.Repo.Migrations.UseStringLtiIdentifiers do
  use Ecto.Migration

  # LTI 1.3 deployment ids and resource link ids are opaque strings. Moodle happens to
  # use integers, Canvas does not (deployment "1234:9f3c…", resource link UUIDs), so the
  # integer columns made every Canvas registration and launch fail.
  def up do
    execute(
      "ALTER TABLE lti_13_deployments ALTER COLUMN deployment_id TYPE varchar(255) USING deployment_id::text"
    )

    execute(
      "ALTER TABLE lti_13_resources ALTER COLUMN resource_id TYPE varchar(255) USING resource_id::text"
    )
  end

  # Fails if any non-integer id has been stored since.
  def down do
    execute(
      "ALTER TABLE lti_13_resources ALTER COLUMN resource_id TYPE integer USING resource_id::integer"
    )

    execute(
      "ALTER TABLE lti_13_deployments ALTER COLUMN deployment_id TYPE integer USING deployment_id::integer"
    )
  end
end
