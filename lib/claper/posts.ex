defmodule Claper.Posts do
  @moduledoc """
  The Posts context.
  """

  import Ecto.Query, warn: false
  alias Claper.Repo

  alias Claper.Posts.{Post, PostReply}

  @doc """
  Get event posts

  """
  def list_posts(event_id, preload \\ []) do
    from(p in Post,
      join: e in Claper.Events.Event,
      on: p.event_id == e.id,
      select: p,
      where: e.uuid == ^event_id,
      where: p.approved == true,
      where: is_nil(p.deleted_at),
      order_by: [asc: p.id]
    )
    |> Repo.all()
    |> Repo.preload(preload)
    |> Repo.preload(replies: :user)
  end

  @doc """
  Get event posts which are questions

  """
  def list_questions(event_id, preload \\ [], sort \\ :date) do
    query =
      from(p in Post,
        join: e in assoc(p, :event),
        where: e.uuid == ^event_id and like(p.body, "%?%"),
        where: p.approved == true,
        where: is_nil(p.deleted_at)
      )

    query =
      case sort do
        :likes -> from(p in query, order_by: [desc: p.like_count])
        _ -> from(p in query, order_by: [asc: p.id])
      end

    query
    |> Repo.all()
    |> Repo.preload(preload)
    |> Repo.preload(replies: :user)
  end

  @doc """
  Get only the pinned event posts.
  """
  def list_pinned_posts(event_id, preload \\ []) do
    from(p in Post,
      join: e in Claper.Events.Event,
      on: p.event_id == e.id,
      select: p,
      # Only pinned posts
      where: e.uuid == ^event_id and p.pinned == true,
      where: p.approved == true,
      where: is_nil(p.deleted_at),
      order_by: [asc: p.id]
    )
    |> Repo.all()
    |> Repo.preload(preload)
    |> Repo.preload(replies: :user)
  end

  @doc """
  Get only the unpinned event posts.
  """
  def list_unpinned_posts(event_id, preload \\ []) do
    from(p in Post,
      join: e in Claper.Events.Event,
      on: p.event_id == e.id,
      select: p,
      # Only unpinned posts
      where: e.uuid == ^event_id and p.pinned == false,
      where: p.approved == true,
      where: is_nil(p.deleted_at),
      order_by: [asc: p.id]
    )
    |> Repo.all()
    |> Repo.preload(preload)
    |> Repo.preload(replies: :user)
  end

  @doc """
  Get event posts held for moderation (not approved and not deleted).
  """
  def list_pending_posts(event_id, preload \\ []) do
    from(p in Post,
      join: e in Claper.Events.Event,
      on: p.event_id == e.id,
      select: p,
      where: e.uuid == ^event_id,
      where: p.approved == false,
      where: is_nil(p.deleted_at),
      order_by: [asc: p.id]
    )
    |> Repo.all()
    |> Repo.preload(preload)
    |> Repo.preload(replies: :user)
  end

  @doc """
  Returns true when a post is visible to everyone: approved and not deleted.
  """
  def published?(%Post{approved: true, deleted_at: nil}), do: true
  def published?(_post), do: false

  def reacted_posts(event_id, user_id, icon) when is_number(user_id) do
    from(reaction in Claper.Posts.Reaction,
      join: post in Claper.Posts.Post,
      on: reaction.post_id == post.id,
      where:
        reaction.icon == ^icon and reaction.user_id == ^user_id and
          post.event_id == ^event_id,
      distinct: true,
      select: reaction.post_id
    )
    |> Repo.all()
  end

  def reacted_posts(event_id, attendee_identifier, icon) do
    from(reaction in Claper.Posts.Reaction,
      join: post in Claper.Posts.Post,
      on: reaction.post_id == post.id,
      where:
        reaction.icon == ^icon and
          reaction.attendee_identifier == ^attendee_identifier and post.event_id == ^event_id,
      distinct: true,
      select: reaction.post_id
    )
    |> Repo.all()
  end

  @doc """
  Gets a single post.

  Raises `Ecto.NoResultsError` if the Post does not exist.

  ## Examples

      iex> get_post!("123e4567-e89b-12d3-a456-426614174000")
      %Post{}

      iex> get_post!("123e4567-e89b-12d3-a456-426614174123")
      ** (Ecto.NoResultsError)

  """
  def get_post!(id, preload \\ []) do
    Post
    |> Repo.get_by!(uuid: id)
    |> Repo.preload(preload)
    |> Repo.preload(replies: :user)
  end

  @doc """
  Gets a single post scoped to the given event.

  Returns `nil` if the post does not exist, does not belong to the event, or
  has been deleted.
  """
  def get_post_for_event(uuid, event_id, preload \\ []) do
    from(p in Post,
      where: p.uuid == ^uuid and p.event_id == ^event_id and is_nil(p.deleted_at)
    )
    |> Repo.one()
    |> case do
      nil -> nil
      post -> post |> Repo.preload(preload) |> Repo.preload(replies: :user)
    end
  end

  @doc """
  Creates a post from trusted attributes, including moderation fields.

  Attendee-submitted attributes must use `create_attendee_post/3` instead.

  ## Examples

      iex> create_post(event, %{field: value})
      {:ok, %Post{}}

      iex> create_post(event, %{field: bad_value})
      {:error, %Ecto.Changeset{}}

  """
  def create_post(event, attrs) do
    approved = not moderation_enabled?(get_presentation_state(event))

    %Post{approved: approved}
    |> Map.put(:event, event)
    |> Post.changeset(attrs)
    |> Repo.insert(returning: [:uuid])
    |> broadcast_new_post()
  end

  @doc """
  Creates an attendee message from body content and a server-authenticated actor.

  The actor carries the session user or attendee identifier and the server-held
  nickname. Attribution, slide position, and chat permissions are never taken
  from submitted attributes. Moderation fields remain available only through
  the trusted post creation and update paths. When moderation is on, messages
  from the event host and the event's facilitators are published without going
  through the queue.
  """
  def create_attendee_post(event, actor, attrs) do
    state = get_presentation_state(event)

    with %Claper.Presentations.PresentationState{} <- state,
         {:ok, author_attrs} <- post_author_attrs(actor),
         :ok <- attendee_chat_allowed(state, author_attrs.name) do
      Post
      |> struct(
        Map.merge(author_attrs, %{
          event: event,
          position: state.position,
          approved: not moderation_enabled?(state) or moderates_event?(event, actor)
        })
      )
      |> Post.attendee_changeset(attrs)
      |> Repo.insert(returning: [:uuid])
      |> broadcast_new_post()
    else
      nil -> {:error, :not_found}
      error -> error
    end
  end

  @doc """
  Approves a post held for moderation and publishes it to everyone.
  """
  def approve_post(%Post{} = post) do
    with {:ok, _} <-
           post
           |> Post.approval_changeset(%{approved: true})
           |> Ecto.Changeset.apply_action(:update) do
      now = NaiveDateTime.utc_now() |> NaiveDateTime.truncate(:second)

      from(p in Post,
        where: p.id == ^post.id and p.approved == false and is_nil(p.deleted_at)
      )
      |> Repo.update_all(set: [approved: true, updated_at: now])
      |> case do
        {1, _} -> broadcast({:ok, %{post | approved: true, updated_at: now}}, :post_created)
        {0, _} -> {:error, :not_approvable}
      end
    end
  end

  @doc """
  Rejects a post held for moderation. The row is kept with `deleted_at` set.
  """
  def reject_post(%Post{} = post), do: soft_delete_post(post)

  @doc """
  Updates a post.

  ## Examples

      iex> update_post(post, %{field: new_value})
      {:ok, %Post{}}

      iex> update_post(post, %{field: bad_value})
      {:error, %Ecto.Changeset{}}

  """
  def update_post(%Post{} = post, attrs) do
    changeset = Post.changeset(post, attrs)

    result = changeset |> Repo.update()

    result |> broadcast(:post_updated)
  end

  @doc """
  Adds a reply when the actor is an event host or the original post author.
  """
  def create_post_reply(event, post_uuid, actor, body) do
    with %Post{} = post <- get_post_for_event(post_uuid, event.id, [:event]),
         {:ok, author_attrs} <- reply_author_attrs(event, post, actor),
         attrs <-
           Map.merge(author_attrs, %{
             body: normalize_reply_body(body),
             post_id: post.id
           }),
         {:ok, reply} <-
           %PostReply{}
           |> PostReply.changeset(attrs)
           |> Repo.insert(returning: [:uuid]) do
      broadcast_post(post, :post_updated)
      {:ok, reply}
    else
      nil -> {:error, :not_found}
      error -> error
    end
  end

  @doc """
  Deletes a reply when the actor authored it or is an event host.
  """
  def delete_post_reply(event, reply_uuid, actor) do
    with %PostReply{} = reply <- get_post_reply_for_event(reply_uuid, event.id),
         true <- can_delete_reply?(event, reply, actor),
         {:ok, deleted_reply} <- Repo.delete(reply) do
      broadcast_post(reply.post, :post_updated)
      {:ok, deleted_reply}
    else
      nil -> {:error, :not_found}
      false -> {:error, :forbidden}
      error -> error
    end
  end

  @doc """
  Pins or unpins a post based on its current state.

  ## Examples

      iex> toggle_pin_post(post)
      {:ok, %Post{}}

      iex> toggle_pin_post(invalid_post)
      {:error, %Ecto.Changeset{}}

  """
  def toggle_pin_post(%Post{} = post) do
    # Toggling the pinned state
    new_pinned_state = not post.pinned
    changeset = Post.changeset(post, %{pinned: new_pinned_state})

    result = changeset |> Repo.update()

    # Broadcast the appropriate message based on the new state
    broadcast_message =
      if new_pinned_state do
        :post_pinned
      else
        :post_unpinned
      end

    result |> broadcast(broadcast_message)
  end

  @doc """
  Deletes a post. The row is kept with `deleted_at` set and every read path
  filters it out.

  ## Examples

      iex> delete_post(post)
      {:ok, %Post{}}

      iex> delete_post(post)
      {:error, %Ecto.Changeset{}}

  """
  def delete_post(%Post{} = post), do: soft_delete_post(post)

  defp soft_delete_post(%Post{} = post) do
    now = NaiveDateTime.utc_now() |> NaiveDateTime.truncate(:second)

    # Conditional, so a second delete of the same message cannot re-stamp
    # `deleted_at` and broadcast `:post_deleted` a second time. A caller that
    # still holds a struct loaded before a concurrent delete must be a no-op
    # too, and an in-memory `deleted_at` check cannot see that.
    from(p in Post, where: p.id == ^post.id and is_nil(p.deleted_at))
    |> Repo.update_all(set: [deleted_at: now, updated_at: now])
    |> case do
      {1, _} -> broadcast({:ok, %{post | deleted_at: now, updated_at: now}}, :post_deleted)
      _ -> {:ok, Repo.get(Post, post.id) || post}
    end
  end

  def delete_all_posts(:attendee_identifier, attendee_identifier, event) do
    posts =
      from(post in Claper.Posts.Post,
        where: post.attendee_identifier == ^attendee_identifier and post.event_id == ^event.id,
        where: is_nil(post.deleted_at)
      )
      |> Repo.all()

    for post <- posts do
      delete_post(%{post | event: event})
    end
  end

  def delete_all_posts(:user_id, user_id, event) do
    posts =
      from(post in Claper.Posts.Post,
        where: post.user_id == ^user_id and post.event_id == ^event.id,
        where: is_nil(post.deleted_at)
      )
      |> Repo.all()

    for post <- posts do
      delete_post(%{post | event: event})
    end
  end

  alias Claper.Posts.Reaction

  @doc """
  Gets a single reaction.

  Raises `Ecto.NoResultsError` if the Reaction does not exist.

  ## Examples

      iex> get_reaction!(123)
      %Reaction{}

      iex> get_reaction!(456)
      ** (Ecto.NoResultsError)

  """
  def get_reaction!(id), do: Repo.get!(Reaction, id)

  @doc """
  Creates a reaction.

  ## Examples

      iex> create_reaction(%{field: value})
      {:ok, %Reaction{}}

      iex> create_reaction(%{field: bad_value})
      {:error, %Ecto.Changeset{}}

  """
  def create_reaction(%{post: nil} = attrs), do: create_reaction(%{attrs | post: %Post{}})

  def create_reaction(%{post: post} = attrs) do
    case %Reaction{}
         |> Map.put(:post_id, post.id)
         |> Reaction.changeset(attrs)
         |> Repo.insert() do
      {:ok, reaction} ->
        broadcast({:ok, post}, :reaction_added)
        {:ok, reaction}

      {:error, changeset} ->
        {:error, changeset}
    end
  end

  @doc """
  Deletes a reaction.

  ## Examples

      iex> delete_reaction(reaction)
      {:ok, %Reaction{}}

      iex> delete_reaction(reaction)
      {:error, %Ecto.Changeset{}}

  """
  def delete_reaction(%{user_id: user_id, post: post, icon: icon} = _params)
      when is_integer(user_id) do
    with reaction <- Repo.get_by!(Reaction, post_id: post.id, user_id: user_id, icon: icon) do
      Repo.delete(reaction)
      broadcast({:ok, post}, :reaction_removed)
    end
  end

  def delete_reaction(
        %{attendee_identifier: attendee_identifier, post: post, icon: icon} = _params
      ) do
    with reaction <-
           Repo.get_by!(Reaction,
             post_id: post.id,
             attendee_identifier: attendee_identifier,
             icon: icon
           ) do
      Repo.delete(reaction)
      broadcast({:ok, post}, :reaction_removed)
    end
  end

  defp get_presentation_state(%{id: event_id}) when not is_nil(event_id) do
    from(e in Claper.Events.Event,
      join: presentation in assoc(e, :presentation_file),
      join: state in assoc(presentation, :presentation_state),
      where: e.id == ^event_id,
      select: state
    )
    |> Repo.one()
  end

  defp get_presentation_state(_event), do: nil

  defp moderation_enabled?(%Claper.Presentations.PresentationState{moderation_enabled: true}),
    do: true

  defp moderation_enabled?(_state), do: false

  defp broadcast_new_post({:ok, %Post{approved: false}} = result),
    do: broadcast(result, :post_pending)

  defp broadcast_new_post(result), do: broadcast(result, :post_created)

  defp post_author_attrs({:user, %Claper.Accounts.User{id: user_id}, name})
       when is_integer(user_id) do
    {:ok, %{user_id: user_id, name: normalize_author_name(name)}}
  end

  defp post_author_attrs({:attendee, identifier, name})
       when is_binary(identifier) and identifier != "" do
    {:ok, %{attendee_identifier: identifier, name: normalize_author_name(name)}}
  end

  defp post_author_attrs(_actor), do: {:error, :forbidden}

  defp moderates_event?(event, {:user, %Claper.Accounts.User{} = user, _name}) do
    event.user_id == user.id || Claper.Events.led_by?(user.email, event)
  end

  defp moderates_event?(_event, _actor), do: false

  defp attendee_chat_allowed(state, name) do
    cond do
      state.chat_enabled == false ->
        {:error, :chat_disabled}

      state.anonymous_chat_enabled == false and name in [nil, ""] ->
        {:error, :nickname_required}

      true ->
        :ok
    end
  end

  defp get_post_reply_for_event(uuid, event_id) do
    from(reply in PostReply,
      join: post in assoc(reply, :post),
      where: reply.uuid == ^uuid and post.event_id == ^event_id
    )
    |> Repo.one()
    |> case do
      nil -> nil
      reply -> Repo.preload(reply, post: :event)
    end
  end

  defp reply_author_attrs(event, _post, {:user, user, _name})
       when event.user_id == user.id do
    {:ok, %{author_role: :host, user_id: user.id}}
  end

  defp reply_author_attrs(event, post, {:user, user, name}) do
    cond do
      Claper.Events.led_by?(user.email, event) ->
        {:ok, %{author_role: :host, user_id: user.id}}

      post.user_id == user.id ->
        {:ok,
         %{author_role: :attendee, user_id: user.id, author_name: normalize_author_name(name)}}

      true ->
        {:error, :forbidden}
    end
  end

  defp reply_author_attrs(_event, post, {:attendee, attendee_identifier, name}) do
    if post.attendee_identifier == attendee_identifier and not is_nil(attendee_identifier) do
      {:ok,
       %{
         author_role: :attendee,
         attendee_identifier: attendee_identifier,
         author_name: normalize_author_name(name)
       }}
    else
      {:error, :forbidden}
    end
  end

  defp can_delete_reply?(event, reply, {:user, user, _name}) do
    event.user_id == user.id || Claper.Events.led_by?(user.email, event) ||
      reply.user_id == user.id
  end

  defp can_delete_reply?(_event, reply, {:attendee, attendee_identifier, _name}) do
    not is_nil(attendee_identifier) && reply.attendee_identifier == attendee_identifier
  end

  defp normalize_reply_body(body) when is_binary(body), do: String.trim(body)
  defp normalize_reply_body(body), do: body

  defp normalize_author_name(name) when name in [nil, ""], do: nil
  defp normalize_author_name(name), do: name

  defp broadcast_post(post, event) do
    post
    |> Repo.preload([:event, replies: :user], force: true)
    |> then(&Phoenix.PubSub.broadcast(Claper.PubSub, "event:#{&1.event.uuid}", {event, &1}))
  end

  defp broadcast({:error, _reason} = error, _event), do: error

  defp broadcast({:ok, post}, event) do
    post = Repo.preload(post, [:event, replies: :user], force: true)
    Phoenix.PubSub.broadcast(Claper.PubSub, "event:#{post.event.uuid}", {event, post})
    {:ok, post}
  end
end
