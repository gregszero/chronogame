defmodule Chronogame.Storage do
  @moduledoc """
  Object storage for crash attachments and feedback screenshots.

  Uses AWS S3 with presigned URLs when `AWS_S3_BUCKET` is set. Otherwise files
  stay on local disk (`LOCAL_UPLOAD_ROOT`, `/app/uploads` in production) so
  screenshot uploads keep working without a bucket.
  """

  @token_salt "chronogame-upload"
  @default_max_upload_bytes 5_242_880

  def config, do: Application.get_env(:chronogame, __MODULE__, [])

  def adapter, do: Keyword.get(config(), :adapter, :local)

  def enabled?, do: adapter() in [:s3, :local]

  def inline_limit, do: Keyword.get(config(), :attachment_inline_limit, 8_192)

  def max_upload_bytes, do: Keyword.get(config(), :max_upload_bytes, @default_max_upload_bytes)

  def put(key, body, content_type \\ "application/octet-stream")

  def put(key, body, content_type) when is_binary(key) and is_binary(body) do
    put(key, body, content_type, [])
  end

  def put(key, body, content_type, opts)
      when is_binary(key) and is_binary(body) and is_list(opts) do
    max_bytes = Keyword.get(opts, :max_bytes, max_upload_bytes())

    cond do
      byte_size(body) > max_bytes ->
        {:error, :too_large}

      true ->
        case adapter() do
          :s3 -> put_s3(key, body, content_type)
          :local -> put_local(key, body)
          _ -> {:error, :disabled}
        end
    end
  end

  def get(key) when is_binary(key) do
    case adapter() do
      :s3 -> get_s3(key)
      :local -> get_local(key)
      _ -> {:error, :disabled}
    end
  end

  def delete(key) when is_binary(key) do
    case adapter() do
      :s3 -> delete_s3(key)
      :local -> delete_local(key)
      _ -> :ok
    end
  end

  def presign_put(key, opts \\ []) do
    expires_in = Keyword.get(opts, :expires_in, 900)
    content_type = Keyword.get(opts, :content_type, "application/octet-stream")

    case adapter() do
      :s3 ->
        bucket = Keyword.fetch!(config(), :bucket)
        aws_config = ExAws.Config.new(:s3)

        case ExAws.S3.presigned_url(aws_config, :put, bucket, key,
               expires_in: expires_in,
               query_params: [{"Content-Type", content_type}]
             ) do
          {:ok, url} ->
            {:ok,
             %{url: url, method: "PUT", headers: %{"content-type" => content_type}, key: key}}

          other ->
            other
        end

      :local ->
        token = sign_token(%{key: key, content_type: content_type})

        {:ok,
         %{
           url: "/api/v1/uploads/#{token}",
           method: "PUT",
           headers: %{"content-type" => content_type},
           key: key
         }}

      _ ->
        {:error, :disabled}
    end
  end

  def presign_get(key, opts \\ []) do
    expires_in = Keyword.get(opts, :expires_in, 900)

    case adapter() do
      :s3 ->
        bucket = Keyword.fetch!(config(), :bucket)
        ExAws.S3.presigned_url(ExAws.Config.new(:s3), :get, bucket, key, expires_in: expires_in)

      :local ->
        token = sign_token(%{key: key, op: "get"})
        {:ok, "/uploads/#{token}"}

      _ ->
        {:error, :disabled}
    end
  end

  def verify_token(token) do
    Phoenix.Token.verify(ChronogameWeb.Endpoint, @token_salt, token, max_age: 900)
  end

  def sign_token(payload) do
    Phoenix.Token.sign(ChronogameWeb.Endpoint, @token_salt, payload)
  end

  defp put_s3(key, body, content_type) do
    bucket = Keyword.fetch!(config(), :bucket)

    case ExAws.S3.put_object(bucket, key, body, content_type: content_type) |> ExAws.request() do
      {:ok, _} -> {:ok, key}
      {:error, reason} -> {:error, reason}
    end
  end

  defp get_s3(key) do
    bucket = Keyword.fetch!(config(), :bucket)

    case ExAws.S3.get_object(bucket, key) |> ExAws.request() do
      {:ok, %{body: body}} -> {:ok, body}
      {:error, reason} -> {:error, reason}
    end
  end

  defp delete_s3(key) do
    bucket = Keyword.fetch!(config(), :bucket)

    case ExAws.S3.delete_object(bucket, key) |> ExAws.request() do
      {:ok, _} -> :ok
      {:error, reason} -> {:error, reason}
    end
  end

  defp put_local(key, body) do
    path = local_path(key)
    File.mkdir_p!(Path.dirname(path))
    File.write!(path, body)
    {:ok, key}
  end

  defp get_local(key) do
    case File.read(local_path(key)) do
      {:ok, body} -> {:ok, body}
      {:error, reason} -> {:error, reason}
    end
  end

  defp delete_local(key) do
    case File.rm(local_path(key)) do
      :ok -> :ok
      {:error, :enoent} -> :ok
      {:error, reason} -> {:error, reason}
    end
  end

  defp local_path(key) do
    root = Keyword.get(config(), :local_root, "priv/uploads")
    Path.join(root, safe_key(key))
  end

  defp safe_key(key) do
    key
    |> String.replace("\\", "/")
    |> String.split("/", trim: true)
    |> Enum.reject(&(&1 in [".", ".."]))
    |> Path.join()
  end
end
