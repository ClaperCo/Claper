defmodule Claper.Posts.Post do
  use Ecto.Schema
  import Ecto.Changeset

  @type t :: %__MODULE__{
          id: integer(),
          body: String.t(),
          uuid: Ecto.UUID.t(),
          like_count: integer() | nil,
          love_count: integer() | nil,
          lol_count: integer() | nil,
          name: String.t() | nil,
          attendee_identifier: String.t() | nil,
          position: integer() | nil,
          pinned: boolean() | nil,
          approved: boolean(),
          deleted_at: NaiveDateTime.t() | nil,
          event_id: integer() | nil,
          user_id: integer() | nil,
          reactions: [Claper.Posts.Reaction.t()] | nil,
          replies: [Claper.Posts.PostReply.t()] | nil,
          inserted_at: NaiveDateTime.t(),
          updated_at: NaiveDateTime.t()
        }

  schema "posts" do
    field :body, :string
    field :uuid, :binary_id
    field :like_count, :integer, default: 0
    field :love_count, :integer, default: 0
    field :lol_count, :integer, default: 0
    field :name, :string
    field :attendee_identifier, :string
    field :position, :integer, default: 0
    field :pinned, :boolean, default: false
    field :approved, :boolean, default: true
    field :deleted_at, :naive_datetime

    belongs_to :event, Claper.Events.Event
    belongs_to :user, Claper.Accounts.User
    has_many :reactions, Claper.Posts.Reaction
    has_many :replies, Claper.Posts.PostReply, preload_order: [asc: :id]

    timestamps()
  end

  @doc false
  def changeset(post, attrs) do
    post
    |> cast(attrs, [
      :body,
      :attendee_identifier,
      :user_id,
      :like_count,
      :love_count,
      :lol_count,
      :name,
      :position,
      :pinned
    ])
    |> validate_content()
  end

  @doc false
  def attendee_changeset(post, attrs) do
    post
    |> cast(attrs, [:body])
    |> validate_content()
  end

  @doc """
  A changeset for the moderation decision. Only `:approved` is cast, so it is
  never reachable from `changeset/2` or `attendee_changeset/2`.
  """
  def approval_changeset(post, attrs) do
    changeset =
      post
      |> cast(attrs, [:approved])
      |> validate_required([:approved])

    if is_nil(post.deleted_at),
      do: changeset,
      else: add_error(changeset, :deleted_at, "post has been deleted")
  end

  @doc """
  A changeset for marking a post as deleted (moderator reject or delete).
  """
  def reject_changeset(post, attrs \\ %{}) do
    now = NaiveDateTime.utc_now() |> NaiveDateTime.truncate(:second)

    post
    |> change(deleted_at: now)
    |> cast(attrs, [:deleted_at])
  end

  defp validate_content(changeset) do
    changeset
    |> validate_required([:body, :position])
    |> validate_length(:body, min: 2, max: 255)
  end

  def nickname_changeset(post, attrs) do
    post
    |> cast(attrs, [:name])
    |> validate_required([:name])
    |> validate_length(:name, min: 2, max: 20)
  end
end
